# =============================================================================
# dw_indicator_register -- the indicator register: one home for each
# indicator's metadata
# =============================================================================
#
# A consumer repository keeps, in its metadata folder (DW-Production:
# 01_dw_prep/010_metadata/, next to run_plan.yml):
#   register/_schema.yml          what each field means, which file it lives
#                                 in, its type, whether it is required, its
#                                 allowed values, where it is published
#   register/<sector>.yml         the sector master: its indicators, and how
#                                 DW makes each one
#   register/<sector>/<CODE>.yml  a deep dive, optional: how one indicator is
#                                 described and how it reports on results
#                                 (the schema's `layout:` can put the masters
#                                 and deep dives elsewhere, such as a folder
#                                 per sector; the schema's own path is fixed)
#   _system/                      optional: a folder that holds register/ and
#                                 generated/ in place of the metadata folder,
#                                 so that only the sectors' folders are beside
#                                 it (.dw_reg_base())
#   reference/                    frozen copies of outside sources (the
#                                 codelist, the pending list, RDM), keyed by code
#   generated/                    tables made from all of the above, written
#                                 only by dw_indicator_register(write = TRUE)
#
# dw_indicator_register() reads the register, merges each master's defaults,
# reads every value with the type the schema gives it, and validates (#462,
# plan sections 3.2, 3.4 and 3.9). A broken schema stops the call. Everything
# about the register files is a finding of a kind: a warning, unless the
# schema's `enforcement:` sets that kind to error, or strict = TRUE makes
# every kind an error for one call (D18).
#
# dw_indicator_register_seed() (#500) writes a sector's deep dives from a
# reference (RDM by default): the deep-dive fields whose `compare:` names
# it, copied as they are, so that the register starts the same as the
# published copy and its owners keep the files from then on. It writes only
# register/<sector>/, and never replaces a deep dive unless asked.
#
# Kinds made here: register_files, required_fields, allowed_values, codelist,
# downstream and generated, and plan_register when dw_run() reads the
# register with its run plan. The schema also names deposit, after_export
# and script_scan; dw_run()'s `check` action and the end of an export make
# those (#462, PR 5).
#
# The seam for dw_run() (#462): internal functions, not exported.
#   .dw_register_dir(dir)          the metadata folder: `dir`, else the folder
#                                  of the project profile's dw_run_plan, else
#                                  its dwMetaData, else projectFolder
#   .dw_register_load(dir, ...)    read, merge, type and validate; raises
#                                  nothing and writes nothing; returns the
#                                  register, the findings with their severity,
#                                  and the generated tables as text
#   .dw_register_codes(x, ...)     the register's codes and their status, by
#                                  sector and domain: for dw_run()'s selection
#                                  and the plan-against-register rules
#   .dw_register_raise(findings)   a warning for each kind that warns, then one
#                                  error for the kinds set to stop
#   .dw_register_counts(findings)  the number of findings of each kind, for a
#                                  run's summary
#
# Mode contract: reads the register and reference/ only, never the deposit.
# Writes generated/ only with write = TRUE, with a plain writer (UTF-8, LF),
# not dw_save(), which adds sidecars and can ask before overwriting. The
# tables depend on the register and reference/ alone (no clock, user or
# path), so the same files always give the same bytes.
#
# YAML is read with R's yaml package, with every plain scalar kept as the
# text written: unhandled, yaml reads 1.10 as 1.1, 2.2 as a number, 012 as 10
# and Yes as TRUE. Each value then takes the type the schema gives it.
#
# R only for now; Python follows (#462).

# ============================================================================
# Constants
# ============================================================================

# Every kind of finding, in the order findings are listed; the schema's
# `enforcement:` sets each to warn (the default) or error.
.dw_reg_kinds <- c("register_files", "required_fields", "allowed_values", "codelist", "plan_register",
                   "deposit", "after_export", "downstream", "script_scan", "generated")
.dw_reg_types <- c("string", "logical", "integer", "date", "string_or_by_sex")
.dw_reg_field_keys <- c("file", "scope", "label", "description", "type", "required", "required_if",
                        "expected", "values", "values_from", "compare", "csv")
# The named conditions `required_if` can take.
.dw_reg_conditions <- c("sector_has_domains")
# The keys a sector master keeps for itself, beside its sector-wide fields.
.dw_reg_master_keys <- c("defaults", "uses", "indicators")
.dw_reg_sexes <- c("_T", "F", "M")
.dw_reg_csv_fixed <- c("INDICATOR", "SECTOR", "SOURCE_FILE", "DEEP_DIVE")
.dw_reg_table_names <- c("indicator_register.csv", "metadata_completeness.csv",
                         "downstream_differences.csv", "register.schema.json")
# Where the masters and the deep dives are, relative to the metadata folder,
# unless the schema's `layout:` says otherwise. `{sector}` stands for the
# sector and `{code}` for the indicator's code, which names the file.
.dw_reg_layout_default <- list(master = "register/{sector}.yml", deep_dive = "register/{sector}/{code}.yml")
.dw_reg_layout_keys <- c("master", "deep_dive")
# The folder that may hold register/ and generated/ in place of the metadata
# folder itself.
.dw_reg_system <- "_system/"
# The tables in generated/.
.dw_reg_table_names <- c("indicator_register.csv", "metadata_completeness.csv", "downstream_differences.csv",
                         "register.schema.json")
# The columns of a sector's comparison table (the layout's `compare`).
.dw_reg_compare_cols <- c("INDICATOR", "FIELD", "TARGET", "REGISTER_VALUE", "TARGET_VALUE", "RESULT")

# ============================================================================
# Small helpers
# ============================================================================

#' Is it a YAML map (a named list; an empty map counts)?
#' @keywords internal
#' @noRd
.dw_reg_is_map <- function(x) is.list(x) && !is.null(names(x))

#' Is it one plain value?
#' @keywords internal
#' @noRd
.dw_reg_is_scalar <- function(x) is.atomic(x) && length(x) == 1L

#' One text value of a schema key, or `default` when it is not given
#' @keywords internal
#' @noRd
.dw_reg_text1 <- function(x, default = NA_character_) {
	if (is.null(x) || !.dw_reg_is_scalar(x) || is.na(x)) return(default)
	x <- trimws(as.character(x))
	if (nzchar(x)) x else default
}

#' A path that does not depend on the working folder?
#' @keywords internal
#' @noRd
.dw_reg_is_abs <- function(p) grepl("^(/|\\\\|[A-Za-z]:[/\\\\]|~)", p)

#' Where register/ and generated/ are: the metadata folder, or `_system/` in it
#'
#' The schema says where everything else is, so its own place cannot be a
#' setting: it is looked for in `register/`, then in `_system/register/`. A
#' folder without a schema counts only when neither has one, so an empty
#' `register/` left behind by a move does not hide the register.
#'
#' @param dir The metadata folder.
#' @param fn The calling function's name, for the envelope.
#' @return `""`, `"_system/"`, or `NA` when there is no register. Stops when
#'   both places have a schema.
#' @keywords internal
#' @noRd
.dw_reg_base <- function(dir, fn = "dw_indicator_register") {
	bases <- c("", .dw_reg_system)
	has <- file.exists(file.path(dir, paste0(bases, "register/_schema.yml")))
	if (all(has)) {
		stop(sprintf(paste0(
			"[cso_toolkit.%s] There are two registers in %s: register/_schema.yml and _system/register/_schema.yml.\n",
			"  Why: only one can be the register, and reading either would hide the other.\n",
			"  Fix: keep the one in use, and move or delete the other register/ folder."), fn, dir), call. = FALSE)
	}
	if (!any(has)) has <- dir.exists(file.path(dir, paste0(bases, "register")))
	if (any(has)) bases[has][1L] else NA_character_
}

#' The default layout, for a register in the metadata folder or in `_system/`
#' @keywords internal
#' @noRd
.dw_reg_layout_at <- function(base = "") lapply(.dw_reg_layout_default, function(x) paste0(base, x))

#' The path of a master, a deep dive or a comparison table, from the layout
#'
#' @param lay The schema's `layout` (templates with `{sector}` and `{code}`).
#' @param what `"master"`, `"deep_dive"` or `"compare"`.
#' @param code The code, for a deep dive; `"<CODE>"` for any of them.
#' @return The path, relative to the metadata folder, with `/`.
#' @keywords internal
#' @noRd
.dw_reg_path <- function(lay, what, sector, code = "<CODE>") {
	p <- gsub("{sector}", sector, lay[[what]], fixed = TRUE)
	if (what == "deep_dive") p <- gsub("{code}", code, p, fixed = TRUE)
	p
}

#' The folder the layout puts a sector's masters or deep dives in, with a `/`
#' @keywords internal
#' @noRd
.dw_reg_folder <- function(lay, what, sector) {
	d <- dirname(.dw_reg_path(lay, what, sector, "x"))
	if (d == ".") "" else paste0(d, "/")
}

#' Text as a regular expression that matches it and nothing else
#' @keywords internal
#' @noRd
.dw_reg_rx_escape <- function(x) gsub("([][{}()+*^$|\\\\?.])", "\\\\\\1", x)

#' One segment of a layout template, as a regular expression
#'
#' @return `rx`, anchored, with one group per placeholder, and `names`, the
#'   placeholders in the order of the groups (none for a literal segment).
#' @keywords internal
#' @noRd
.dw_reg_seg_rx <- function(seg) {
	m <- gregexpr("\\{(sector|code)\\}", seg)[[1]]
	if (m[1] == -1L) return(list(rx = paste0("^", .dw_reg_rx_escape(seg), "$"), names = character(0)))
	starts <- as.integer(m)
	lens <- attr(m, "match.length")
	rx <- ""
	nms <- character(0)
	pos <- 1L
	for (i in seq_along(starts)) {
		rx <- paste0(rx, .dw_reg_rx_escape(substr(seg, pos, starts[i] - 1L)), "([^/]+)")
		nms <- c(nms, substr(seg, starts[i] + 1L, starts[i] + lens[i] - 2L))
		pos <- starts[i] + lens[i]
	}
	list(rx = paste0("^", rx, .dw_reg_rx_escape(substr(seg, pos, nchar(seg))), "$"), names = nms)
}

#' The files a layout template matches, with the sector and code each names
#'
#' Walks the template's segments under `dir`, matching each one against the
#' folder's entries: a literal segment must be an entry spelled exactly so,
#' also where the file system ignores case, so that every machine reads the
#' same register; a segment with `{sector}` or `{code}` takes each entry that
#' fits. Files only, sorted by path; folders that do not exist give nothing.
#'
#' @param ext The extension in place of the template's `.yml`: `".yaml"`, with
#'   `ignore_case = TRUE`, finds the files to warn about.
#' @param ignore_case Match the file's name, the last segment, in any case.
#'   Folders are always matched as spelled.
#' @return A data frame: `rel` (the path, relative to `dir`, with `/`),
#'   `sector` and `code` (`NA` for a master).
#' @keywords internal
#' @noRd
.dw_reg_find <- function(dir, template, ext = ".yml", ignore_case = FALSE) {
	segs <- strsplit(sub("\\.yml$", ext, template), "/", fixed = TRUE)[[1]]
	hits <- list()
	walk <- function(path, i, vals) {
		here <- if (nzchar(path)) file.path(dir, path) else dir
		s <- .dw_reg_seg_rx(segs[i])
		ic <- ignore_case && i == length(segs)
		cand <- if (length(s$names)) list.files(here) else list.files(here, all.files = TRUE, no.. = TRUE)
		cand <- cand[grepl(s$rx, cand, ignore.case = ic)]
		for (cd in cand) {
			full <- if (nzchar(path)) paste0(path, "/", cd) else cd
			v <- vals
			if (length(s$names)) v[s$names] <- regmatches(cd, regexec(s$rx, cd, ignore.case = ic))[[1]][-1L]
			if (i == length(segs)) {
				if (file.exists(file.path(dir, full)) && !dir.exists(file.path(dir, full))) hits[[length(hits) + 1L]] <<- c(rel = full, v)
			} else if (dir.exists(file.path(dir, full))) {
				walk(full, i + 1L, v)
			}
		}
	}
	walk("", 1L, c(sector = NA_character_, code = NA_character_))
	out <- data.frame(rel = vapply(hits, `[[`, "", "rel"), sector = vapply(hits, `[[`, "", "sector"),
	                  code = vapply(hits, `[[`, "", "code"), stringsAsFactors = FALSE)
	out[order(out$rel, method = "radix"), , drop = FALSE]
}

#' What is wrong with a schema's `layout:`, if anything
#'
#' @param base Where the register is (see [.dw_reg_base()]).
#' @return The problems, as the schema check lists them; none when it is fine.
#' @keywords internal
#' @noRd
.dw_reg_layout_check <- function(l, base = "") {
	if (!.dw_reg_is_map(l)) return("`layout` must map `master` and `deep_dive` to a path template each")
	p <- character(0)
	bad <- setdiff(names(l), c(.dw_reg_layout_keys, "compare"))
	if (length(bad)) p <- c(p, sprintf("layout: `%s` is not a key of layout (master, deep_dive, compare)", bad))
	ph <- "\\{(sector|code)\\}"
	for (k in intersect(c(.dw_reg_layout_keys, "compare"), names(l))) {
		ext <- if (k == "compare") "csv" else "yml"
		t <- l[[k]]
		where <- sprintf("layout: `%s`", k)
		if (!.dw_reg_is_scalar(t) || is.na(t) || !nzchar(trimws(as.character(t)))) {
			p <- c(p, sprintf("%s must be one path template, such as %s", where,
			                  if (k == "compare") paste0(base, "{sector}/compare_with_sources.csv") else .dw_reg_layout_at(base)[[k]]))
			next
		}
		t <- as.character(t)
		segs <- strsplit(t, "/", fixed = TRUE)[[1]]
		if (grepl("\\\\", t) || .dw_reg_is_abs(t) || any(segs %in% c("", ".", ".."))) {
			p <- c(p, sprintf("%s must be a path relative to the metadata folder, with / between its folders and no . or .. in it", where))
		}
		if (!grepl(paste0("\\.", ext, "$"), t)) p <- c(p, sprintf("%s must end in .%s", where, ext))
		if (t != trimws(t) || any(segs != trimws(segs))) p <- c(p, sprintf("%s must have no space at the start or the end of the path or of a folder's name", where))
		if (grepl("[<>:\"|?*]", t)) p <- c(p, sprintf("%s must not have any of < > : \" | ? * : no file can be named so on every system", where))
		if (grepl(paste0("^\\.*\\.", ext, "$"), segs[length(segs)])) p <- c(p, sprintf("%s must name the file before its .%s", where, ext))
		rest <- gsub(ph, "", t)
		if (grepl("[{}]", rest)) p <- c(p, sprintf("%s: the only placeholders are {sector} and {code}", where))
		n_s <- lengths(regmatches(t, gregexpr("{sector}", t, fixed = TRUE)))
		n_c <- lengths(regmatches(t, gregexpr("{code}", t, fixed = TRUE)))
		if (n_s != 1L) p <- c(p, sprintf("%s must have {sector} once", where))
		if (k == "master" && n_c != 0L) p <- c(p, sprintf("%s must not have {code}: a master is the sector's", where))
		if (k == "compare" && n_c != 0L) p <- c(p, sprintf("%s must not have {code}: there is one table for each sector", where))
		if (k == "deep_dive") {
			if (n_c != 1L) {
				p <- c(p, sprintf("%s must have {code} once", where))
			} else if (!grepl("{code}", segs[length(segs)], fixed = TRUE)) {
				p <- c(p, sprintf("%s must have {code} in the file's name: the code names its deep dive", where))
			}
		}
		if (any(lengths(regmatches(segs, gregexpr(ph, segs))) > 1L)) {
			p <- c(p, sprintf("%s must have {sector} and {code} in different parts of the path", where))
		}
	}
	if (!length(p)) {
		# A file the register keeps for something else must not fit a template: it would be read as a master or a deep dive
		full <- .dw_reg_layout_at(base)
		for (k in intersect(.dw_reg_layout_keys, names(l))) full[[k]] <- as.character(l[[k]])
		rx_of <- function(t) {
			segs <- strsplit(t, "/", fixed = TRUE)[[1]]
			paste0("^", paste(vapply(segs, function(s) sub("^\\^(.*)\\$$", "\\1", .dw_reg_seg_rx(s)$rx), ""), collapse = "/"), "$")
		}
		fixed <- c(paste0(base, "register/_schema.yml"), "run_plan.yml")
		for (k in .dw_reg_layout_keys) {
			hit <- fixed[grepl(rx_of(full[[k]]), fixed)]
			# A master whose sector would start with _ is never read as one (the default layout and the schema)
			if (k == "master") hit <- hit[!startsWith(vapply(regmatches(hit, regexec(rx_of(full[[k]]), hit)), `[`, "", 2L), "_")]
			if (length(hit)) {
				p <- c(p, sprintf("layout: `%s` matches %s too, which would be read as a %s; give the %s a folder or a file name of their own",
				                  k, paste(hit, collapse = " and "), if (k == "master") "sector master" else "deep dive",
				                  if (k == "master") "masters" else "deep dives"))
			}
		}
		if (grepl(rx_of(full$deep_dive), gsub("{sector}", "s", full$master, fixed = TRUE))) {
			p <- c(p, "layout: `deep_dive` matches a master's path too, so the masters would be read as deep dives; put the deep dives in a folder of their own")
		}
		if (!is.null(l[["compare"]])) {
			own <- paste0(base, "generated/", .dw_reg_table_names)
			# In any case: on Windows and macOS, Generated/ is generated/
			hit <- own[grepl(rx_of(as.character(l[["compare"]])), own, ignore.case = TRUE)]
			if (length(hit)) {
				p <- c(p, sprintf("layout: `compare` matches %s too, which the register writes itself; give the comparison tables a folder or a file name of their own",
				                  paste(hit, collapse = " and ")))
			}
		}
	}
	p
}

#' A YAML 1.1 boolean, read from its text; `NA` when it is not one
#' @param numeric Also read `1` and `0`, as a reference's CSV may write them.
#' @keywords internal
#' @noRd
.dw_reg_logical <- function(s, numeric = FALSE) {
	s <- tolower(trimws(s))
	if (s %in% c("true", "yes", "on", "y") || (numeric && s == "1")) return(TRUE)
	if (s %in% c("false", "no", "off", "n") || (numeric && s == "0")) return(FALSE)
	NA
}

#' A value as it reads in a message
#' @keywords internal
#' @noRd
.dw_reg_show <- function(x) {
	if (is.null(x)) return("not set")
	if (.dw_reg_is_map(x)) return("a map")
	if (is.list(x) || length(x) != 1L) return("a list")
	sprintf("\"%s\"", as.character(x))
}

#' A data frame from a list of columns of one length, names kept as they are
#' @keywords internal
#' @noRd
.dw_reg_df <- function(cols, n) {
	attr(cols, "row.names") <- .set_row_names(as.integer(n))
	class(cols) <- "data.frame"
	cols
}

#' Text compared as text: runs of white space as one space, none at the ends
#' @keywords internal
#' @noRd
.dw_reg_norm <- function(x) trimws(gsub("[[:space:]]+", " ", x))

# ============================================================================
# Reading YAML: every plain scalar as the text written
# ============================================================================

#' The yaml handlers that keep each plain scalar's text
#'
#' Numbers, booleans and timestamps are returned as written. `~` and `null`
#' are not handled, so they stay `NULL`: not set. Map keys go through the
#' same handlers, so a key such as `n` or `y` stays a name.
#' @keywords internal
#' @noRd
.dw_reg_yaml_handlers <- function() {
	keep <- function(x) x
	types <- c("int", "int#hex", "int#oct", "int#base60", "float", "float#fix", "float#base60",
	           "float#nan", "float#inf", "float#neginf", "bool#yes", "bool#no",
	           "timestamp#ymd", "timestamp#iso8601", "timestamp#spaced")
	stats::setNames(rep(list(keep), length(types)), types)
}

#' Parse YAML text with the register's handlers
#' @keywords internal
#' @noRd
.dw_reg_yaml_value <- function(txt) yaml::yaml.load(txt, handlers = .dw_reg_yaml_handlers(), eval.expr = FALSE)

#' A file's text as UTF-8, without a byte-order mark; `NULL` when not text
#' @keywords internal
#' @noRd
.dw_reg_read_text <- function(path) {
	n <- file.size(path)
	bytes <- if (is.na(n) || n == 0) raw(0) else readBin(path, "raw", n = n)
	if (length(bytes) >= 3L && identical(bytes[1:3], as.raw(c(0xef, 0xbb, 0xbf)))) bytes <- bytes[-(1:3)]
	if (any(bytes == as.raw(0))) return(NULL)
	txt <- rawToChar(bytes)
	Encoding(txt) <- "UTF-8"
	if (!validUTF8(txt)) return(NULL)
	txt
}

#' The first line of a file that is not UTF-8 text (it is not valid UTF-8, or
#' holds a NUL byte), counted from 1; `NA` when there is none (#503)
#' @keywords internal
#' @noRd
.dw_reg_bad_line <- function(path) {
	n <- file.size(path)
	bytes <- if (is.na(n) || n == 0) raw(0) else readBin(path, "raw", n = n)
	ends <- c(which(bytes == as.raw(0x0a)), length(bytes) + 1L)
	start <- 1L
	for (i in seq_along(ends)) {
		seg <- if (ends[i] > start) bytes[start:(ends[i] - 1L)] else raw(0)
		if (any(seg == as.raw(0)) || !validUTF8(rawToChar(seg))) return(i)
		start <- ends[i] + 1L
	}
	NA_integer_
}

#' How far a line is indented, in spaces
#' @keywords internal
#' @noRd
.dw_reg_indent <- function(ln) nchar(ln) - nchar(sub("^ +", "", ln))

#' Does a line start the block key `k` (plain or quoted)?
#' @keywords internal
#' @noRd
.dw_reg_is_key_line <- function(ln, k) {
	rest <- sub("^ +", "", ln)
	for (cand in c(k, paste0("'", k, "'"), paste0("\"", k, "\""))) {
		if (startsWith(rest, cand) && grepl("^[ \t]*:([ \t]|$)", substring(rest, nchar(cand) + 1L))) return(TRUE)
	}
	FALSE
}

#' The line of a key path in a YAML file, or of the deepest key of it found
#'
#' Follows block keys one level at a time (`indicators`, then the code, then
#' each segment of a field's path). A key written inside a flow map, such as
#' `unit: {measure: PCNT}`, is not on a line of its own: the line of its
#' parent is returned.
#'
#' @param lines The file's lines.
#' @param keys The key path.
#' @return An integer line number, or `NA`.
#' @keywords internal
#' @noRd
.dw_reg_line_of <- function(lines, keys) {
	if (!length(lines) || !length(keys)) return(NA_integer_)
	found <- NA_integer_
	from <- 1L
	indent <- -1L
	for (k in keys) {
		hit <- NA_integer_
		i <- from
		while (i <= length(lines)) {
			ln <- lines[i]
			if (grepl("^[ \t]*(#|$)", ln)) { i <- i + 1L; next }
			if (indent >= 0L && .dw_reg_indent(ln) <= indent) break
			if (.dw_reg_is_key_line(ln, k)) { hit <- i; break }
			i <- i + 1L
		}
		if (is.na(hit)) return(found)
		found <- hit
		from <- hit + 1L
		indent <- .dw_reg_indent(lines[hit])
	}
	found
}

#' The line a yaml error names
#'
#' The last "line N" in the message, where the parser found the problem. A
#' repeated key's message names no line, so the second of two lines that
#' start the same key in one block is taken.
#' @keywords internal
#' @noRd
.dw_reg_error_line <- function(msg, lines) {
	m <- regmatches(msg, gregexpr("line [0-9]+", msg))[[1]]
	# At the end of the file, the parser names the line after the last one.
	if (length(m)) return(min(as.integer(sub("line ", "", m[length(m)])), max(1L, length(lines))))
	k <- regmatches(msg, regexec("Duplicate map key: '(.*)'", msg))[[1]]
	if (length(k) == 2L) {
		hits <- which(vapply(lines, .dw_reg_is_key_line, logical(1), k = k[2], USE.NAMES = FALSE))
		for (a in hits) {
			ind <- .dw_reg_indent(lines[a])
			for (b in hits[hits > a]) {
				if (.dw_reg_indent(lines[b]) != ind) next
				between <- lines[seq.int(a + 1L, b - 1L)][seq_len(max(0L, b - a - 1L))]
				between <- between[!grepl("^[ \t]*(#|$)", between)]
				# The same block: nothing between them is less indented
				if (!length(between) || all(vapply(between, .dw_reg_indent, 0L) >= ind)) return(b)
			}
		}
	}
	NA_integer_
}

#' Read a YAML file
#'
#' @return `list(ok = TRUE, value, lines)`, or `list(ok = FALSE, line, why,
#'   lines)` when the file is not UTF-8 text or does not parse.
#' @keywords internal
#' @noRd
.dw_reg_yaml <- function(path) {
	txt <- .dw_reg_read_text(path)
	if (is.null(txt)) return(list(ok = FALSE, line = NA_integer_, why = "it is not UTF-8 text", lines = character(0)))
	lines <- if (nzchar(txt)) strsplit(txt, "\r?\n")[[1]] else character(0)
	val <- tryCatch(suppressWarnings(.dw_reg_yaml_value(txt)), error = function(e) e)
	if (inherits(val, "error")) {
		msg <- trimws(gsub("[[:space:]]+", " ", conditionMessage(val)))
		return(list(ok = FALSE, line = .dw_reg_error_line(msg, lines), why = msg, lines = lines))
	}
	list(ok = TRUE, value = val, lines = lines)
}

# ============================================================================
# The schema, and the references it names
# ============================================================================

#' A reference's records keyed by code, flattened to text
#'
#' Nested maps become dotted names; a list becomes its values joined by "; ".
#' @keywords internal
#' @noRd
.dw_reg_flat_text <- function(r, prefix = "") {
	out <- list()
	for (k in names(r)) {
		p <- if (nzchar(prefix)) paste0(prefix, ".", k) else k
		x <- r[[k]]
		if (is.null(x)) next
		if (.dw_reg_is_map(x)) {
			out <- c(out, .dw_reg_flat_text(x, p))
		} else {
			v <- unlist(x, use.names = FALSE)
			out[[p]] <- trimws(paste(as.character(v), collapse = "; "))
		}
	}
	out
}

#' Read a reference: a CSV file, or a YAML file of records keyed by code
#'
#' A YAML reference is a map of records keyed by code (the map's names give
#' the key), or a list of records each with the key; either may sit under a
#' top-level `indicators:`, as in unicefdata's metadata files, whose other
#' top-level names starting with `_` (such as `_metadata`) are skipped. Every
#' value is text; an empty cell is `""`. Either file must be UTF-8 text: a CSV
#' that is not (one saved in Latin-1 by a spreadsheet, say) is reported with
#' its first line that is not, before it is read (#503).
#'
#' @param path The file.
#' @param key The key column.
#' @return A data frame of character columns, or one string saying what is
#'   wrong.
#' @keywords internal
#' @noRd
.dw_reg_read_reference <- function(path, key) {
	ext <- tolower(sub("^.*\\.", "", basename(path)))
	if (ext == "csv") {
		if (is.null(.dw_reg_read_text(path))) {
			ln <- .dw_reg_bad_line(path)
			return(sprintf("it is not UTF-8 text%s; save it as UTF-8",
			               if (is.na(ln)) "" else sprintf(" (line %d)", ln)))
		}
		tab <- tryCatch(data.table::fread(path, colClasses = "character", na.strings = "", encoding = "UTF-8",
		                                  sep = ",", showProgress = FALSE, data.table = FALSE),
		                error = function(e) e, warning = function(w) w)
		if (inherits(tab, "condition")) return(paste("it does not read as CSV:", conditionMessage(tab)))
		for (k in names(tab)) {
			x <- tab[[k]]
			x[is.na(x)] <- ""
			tab[[k]] <- trimws(x)
		}
	} else if (ext %in% c("yml", "yaml")) {
		y <- .dw_reg_yaml(path)
		if (!y$ok) return(sprintf("it does not parse%s: %s", if (is.na(y$line)) "" else sprintf(" (line %d)", y$line), y$why))
		v <- y$value
		if (.dw_reg_is_map(v) && "indicators" %in% names(v)) v <- v[["indicators"]]
		recs <- list()
		if (.dw_reg_is_map(v)) {
			for (nm in names(v)[!startsWith(names(v), "_")]) {
				r <- v[[nm]]
				if (is.null(r)) r <- stats::setNames(list(), character(0))
				if (!.dw_reg_is_map(r)) next
				flat <- .dw_reg_flat_text(r)
				flat[[key]] <- nm
				recs[[length(recs) + 1L]] <- flat
			}
		} else if (is.list(v)) {
			for (r in v) if (.dw_reg_is_map(r)) recs[[length(recs) + 1L]] <- .dw_reg_flat_text(r)
		} else if (!is.null(v)) {
			return("it is neither a map of records keyed by code nor a list of records")
		}
		cols <- unique(c(key, unlist(lapply(recs, names))))
		tab <- .dw_reg_df(stats::setNames(lapply(cols, function(cn)
			vapply(recs, function(r) if (is.null(r[[cn]])) "" else r[[cn]], "")), cols), length(recs))
	} else {
		return("a reference is a .csv or a .yml file")
	}
	if (!key %in% names(tab)) return(sprintf("it has no column `%s`, the key the schema gives it", key))
	tab
}

#' Split `<reference>.<column>`
#' @return `c(reference, column)`, or `NULL`.
#' @keywords internal
#' @noRd
.dw_reg_ref_col <- function(x) {
	m <- regmatches(x, regexec("^([A-Za-z][A-Za-z0-9_]*)\\.(.+)$", x))[[1]]
	if (length(m) == 3L) m[2:3] else NULL
}

#' Read and check `register/_schema.yml`, and read the references it names
#'
#' A broken schema stops the call with one envelope error that lists every
#' problem: the file is missing or does not parse; it has a key it does not
#' know; a field's keys are wrong; a reference's file or key column does not
#' exist; a `compare` or `values_from` names a reference or a column that
#' does not exist (D18's one exception).
#'
#' @param dir The metadata folder.
#' @param fn The calling function's name, for the envelope.
#' @return A list: `file`, `fields` (each field's keys, normalised, with
#'   `path` and `seg`, in the schema's order), `paths`, `groups` (every
#'   proper prefix of a path), `enforcement` (warn or error for each kind)
#'   and `references` (each with `name`, `file`, `key` and `table`).
#' @keywords internal
#' @noRd
.dw_reg_schema <- function(dir, fn) {
	base <- .dw_reg_base(dir, fn)
	if (is.na(base)) base <- ""
	rel <- paste0(base, "register/_schema.yml")
	path <- file.path(dir, rel)
	broken <- function(problems) {
		shown <- utils::head(problems, 25L)
		stop(paste0(
			"[cso_toolkit.", fn, "] The register's schema is broken, so the register was not read: ", rel, "\n",
			paste0("  - ", shown, collapse = "\n"),
			if (length(problems) > 25L) sprintf("\n  - and %d more", length(problems) - 25L) else "", "\n",
			"  Why: a schema that names a reference or a column that does not exist, or has a key it does not ",
			"know, would make the check find nothing where it should find gaps and differences, so it stops ",
			"the call; everything about the register files themselves only warns.\n",
			"  Fix: correct ", rel, " as listed; the toolkit's template, templates/metadata/register/_schema.yml, ",
			"shows every key."), call. = FALSE)
	}
	if (!file.exists(path)) broken("the file does not exist: every register needs its schema")
	y <- .dw_reg_yaml(path)
	if (!y$ok) broken(sprintf("it does not parse%s: %s", if (is.na(y$line)) "" else sprintf(" (line %d)", y$line), y$why))
	s <- y$value
	if (!.dw_reg_is_map(s)) broken("it is not a map with the keys references, enforcement and fields")
	p <- character(0)
	bad <- setdiff(names(s), c("references", "enforcement", "fields", "layout"))
	if (length(bad)) p <- c(p, sprintf("`%s` is not a key of the schema (references, enforcement, fields, layout)", bad))

	# layout: where the masters and the deep dives are (the default: register/)
	lay <- .dw_reg_layout_at(base)
	l <- s[["layout"]]
	if (!is.null(l)) {
		lp <- .dw_reg_layout_check(l, base)
		if (length(lp)) p <- c(p, lp) else for (k in names(l)) lay[[k]] <- as.character(l[[k]])
	}

	# enforcement: warn or error, per kind
	enf <- stats::setNames(rep("warn", length(.dw_reg_kinds)), .dw_reg_kinds)
	e <- s[["enforcement"]]
	if (!is.null(e)) {
		if (!.dw_reg_is_map(e)) {
			p <- c(p, "`enforcement` must map kinds of finding to warn or error")
		} else for (k in names(e)) {
			val <- e[[k]]
			if (!k %in% .dw_reg_kinds) {
				p <- c(p, sprintf("enforcement: `%s` is not a kind of finding (%s)", k, paste(.dw_reg_kinds, collapse = ", ")))
			} else if (!.dw_reg_is_scalar(val) || !tolower(as.character(val)) %in% c("warn", "error")) {
				p <- c(p, sprintf("enforcement: `%s` is %s; use warn or error", k, .dw_reg_show(val)))
			} else {
				enf[[k]] <- tolower(as.character(val))
			}
		}
	}

	# references: frozen tables keyed by code
	refs <- list()
	r <- s[["references"]]
	ref_names <- character(0)
	if (!is.null(r)) {
		if (!.dw_reg_is_map(r)) {
			p <- c(p, "`references` must map each reference's name to its file and key")
		} else for (nm in names(r)) {
			spec <- r[[nm]]
			ref_names <- c(ref_names, nm)
			where <- sprintf("references: `%s`", nm)
			if (!grepl("^[A-Za-z][A-Za-z0-9_]*$", nm)) { p <- c(p, sprintf("%s: a reference's name is letters, digits and _", where)); next }
			if (!.dw_reg_is_map(spec)) { p <- c(p, sprintf("%s must be a map with `file` and `key`", where)); next }
			bad <- setdiff(names(spec), c("file", "key"))
			if (length(bad)) p <- c(p, sprintf("%s: `%s` is not a key of a reference (file, key)", where, bad))
			f <- .dw_reg_text1(spec[["file"]])
			k <- .dw_reg_text1(spec[["key"]])
			if (is.na(f) || is.na(k)) {
				p <- c(p, sprintf("%s needs `file` (its path in the metadata folder) and `key` (its code column)", where))
				next
			}
			rp <- if (.dw_reg_is_abs(f)) f else file.path(dir, f)
			if (!file.exists(rp)) { p <- c(p, sprintf("%s: the file %s does not exist", where, f)); next }
			tab <- .dw_reg_read_reference(rp, k)
			if (is.character(tab)) { p <- c(p, sprintf("%s (%s): %s", where, f, tab)); next }
			refs[[nm]] <- list(name = nm, file = f, key = k, table = tab)
		}
	}

	# The comparison tables are written: none may be a file the register reads
	if (!is.null(lay$compare) && !length(p)) {
		tpl <- strsplit(lay$compare, "{sector}", fixed = TRUE)[[1]]
		rx <- paste0("^", paste(.dw_reg_rx_escape(c(tpl, "")[1:2]), collapse = "[^/]+"), "$")
		for (rf in refs) if (grepl(rx, rf$file, ignore.case = TRUE)) {
			p <- c(p, sprintf("layout: `compare` matches %s too, which is the reference `%s`; give the comparison tables a folder or a file name of their own", rf$file, rf$name))
		}
	}

	# fields
	fields <- list()
	fl <- s[["fields"]]
	if (!.dw_reg_is_map(fl) || !length(fl)) {
		p <- c(p, "`fields` must map each field's path, such as production.unit.measure, to its keys")
		fl <- list()
	}
	for (fp in names(fl)) {
		spec <- fl[[fp]]
		where <- sprintf("fields: `%s`", fp)
		if (!grepl("^[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z_][A-Za-z0-9_]*)*$", fp)) {
			p <- c(p, sprintf("%s is not a field path: names of letters, digits and _, joined by dots", where))
			next
		}
		seg <- strsplit(fp, ".", fixed = TRUE)[[1]]
		if (seg[1] %in% .dw_reg_master_keys) {
			p <- c(p, sprintf("%s: `%s` is a key the sector master keeps for itself (%s)", where, seg[1],
			                  paste(.dw_reg_master_keys, collapse = ", ")))
			next
		}
		if (!.dw_reg_is_map(spec)) { p <- c(p, sprintf("%s must be a map of keys, such as {file: master}", where)); next }
		bad <- setdiff(names(spec), .dw_reg_field_keys)
		if (length(bad)) p <- c(p, sprintf("%s: `%s` is not a key a field can have (%s)", where, bad,
		                                   paste(.dw_reg_field_keys, collapse = ", ")))
		f <- list(path = fp, seg = seg)
		f$file <- .dw_reg_text1(spec[["file"]])
		if (is.na(f$file) || !f$file %in% c("master", "deep_dive")) {
			p <- c(p, sprintf("%s: `file` must be master or deep_dive", where))
			f$file <- "master"
		}
		f$scope <- .dw_reg_text1(spec[["scope"]], "indicator")
		if (!f$scope %in% c("indicator", "sector")) {
			p <- c(p, sprintf("%s: `scope` must be indicator (the default) or sector", where))
			f$scope <- "indicator"
		} else if (f$scope == "sector" && f$file == "deep_dive") {
			p <- c(p, sprintf("%s: a field set once for the sector (scope: sector) lives in the master", where))
		}
		f$type <- .dw_reg_text1(spec[["type"]], "string")
		if (!f$type %in% .dw_reg_types) {
			p <- c(p, sprintf("%s: `type` must be one of %s", where, paste(.dw_reg_types, collapse = ", ")))
			f$type <- "string"
		}
		for (b in c("required", "expected")) {
			val <- spec[[b]]
			l <- if (is.null(val)) FALSE else if (.dw_reg_is_scalar(val)) .dw_reg_logical(as.character(val)) else NA
			if (is.na(l)) { p <- c(p, sprintf("%s: `%s` must be true or false", where, b)); l <- FALSE }
			f[[b]] <- l
		}
		f$required_if <- .dw_reg_text1(spec[["required_if"]])
		if (!is.na(f$required_if) && !f$required_if %in% .dw_reg_conditions) {
			p <- c(p, sprintf("%s: `required_if` must name a condition the toolkit knows (%s)", where,
			                  paste(.dw_reg_conditions, collapse = ", ")))
			f$required_if <- NA_character_
		}
		for (b in c("label", "description", "values_from", "csv")) {
			val <- spec[[b]]
			if (!is.null(val) && !.dw_reg_is_scalar(val)) p <- c(p, sprintf("%s: `%s` must be one text", where, b))
			f[[b]] <- .dw_reg_text1(val)
		}
		f$values <- character(0)
		if (!is.null(spec[["values"]])) {
			vals <- spec[["values"]]
			if (!is.atomic(vals) || !length(vals)) {
				p <- c(p, sprintf("%s: `values` must be a list of the allowed values, such as [a, b]", where))
			} else {
				f$values <- unique(trimws(as.character(vals)))
			}
			if (!f$type %in% c("string", "string_or_by_sex")) {
				p <- c(p, sprintf("%s: `values` is for text fields; this field's type is %s", where, f$type))
			}
		}
		f$compare <- character(0)
		if (!is.null(spec[["compare"]])) {
			if (is.atomic(spec[["compare"]])) f$compare <- unique(trimws(as.character(spec[["compare"]])))
			else p <- c(p, sprintf("%s: `compare` must be <reference>.<column>, or a list of them", where))
		}
		fields[[fp]] <- f
	}

	# across fields
	paths <- names(fields)
	groups <- unique(unlist(lapply(fields, function(f) {
		if (length(f$seg) < 2L) return(character(0))
		vapply(seq_len(length(f$seg) - 1L), function(i) paste(f$seg[seq_len(i)], collapse = "."), "")
	}), use.names = FALSE))
	for (cl in intersect(paths, groups)) {
		p <- c(p, sprintf("fields: `%s` is a field and also holds fields (%s.<name>); a path is one or the other", cl, cl))
	}
	for (need in c("name", "status")) {
		f <- fields[[need]]
		if (is.null(f) || f$file != "master" || f$scope != "indicator") {
			p <- c(p, sprintf("fields: `%s` must be a field of the master, set for each indicator: the register needs it", need))
		}
	}
	top_of <- function(file) unique(unlist(lapply(fields, function(f) if (f$file == file) f$seg[1]), use.names = FALSE))
	for (b in intersect(top_of("master"), top_of("deep_dive"))) {
		p <- c(p, sprintf("fields: `%s` starts fields of both the master and the deep dive; each top-level name belongs to one file", b))
	}
	csv_cols <- character(0)
	for (f in fields) {
		if (is.na(f$csv)) next
		if (!grepl("^[A-Za-z][A-Za-z0-9_]*$", f$csv)) {
			p <- c(p, sprintf("fields: `%s`: `csv` is a column name: letters, digits and _", f$path))
			next
		}
		csv_cols <- c(csv_cols, if (f$type == "string_or_by_sex") paste0(f$csv, c("", "_F", "_M")) else f$csv)
	}
	for (cc in unique(c(csv_cols[duplicated(csv_cols)], intersect(csv_cols, .dw_reg_csv_fixed)))) {
		p <- c(p, sprintf("fields: the column %s is given twice in generated/indicator_register.csv (%s are the table's own)",
		                  cc, paste(.dw_reg_csv_fixed, collapse = ", ")))
	}
	for (f in fields) {
		named <- c(stats::setNames(f$compare, rep("compare", length(f$compare))),
		           if (!is.na(f$values_from)) c(values_from = f$values_from))
		for (i in seq_along(named)) {
			rc <- .dw_reg_ref_col(named[[i]])
			what <- sprintf("fields: `%s`: `%s: %s`", f$path, names(named)[i], named[[i]])
			if (is.null(rc)) { p <- c(p, sprintf("%s must be <reference>.<column>", what)); next }
			if (!rc[1] %in% ref_names) {
				p <- c(p, sprintf("%s names the reference `%s`, which `references:` does not have", what, rc[1]))
				next
			}
			ref <- refs[[rc[1]]]
			if (is.null(ref)) next  # its own problem is listed above
			if (!rc[2] %in% names(ref$table)) p <- c(p, sprintf("%s names the column `%s`, which %s does not have", what, rc[2], ref$file))
		}
	}
	if (length(p)) broken(p)

	# allowed values read from a reference
	for (fp in paths) {
		vf <- fields[[fp]]$values_from
		if (is.na(vf)) next
		rc <- .dw_reg_ref_col(vf)
		v <- refs[[rc[1]]]$table[[rc[2]]]
		fields[[fp]]$values <- sort(unique(c(fields[[fp]]$values, v[nzchar(v)])), method = "radix")
	}
	list(file = rel, fields = fields, paths = paths, groups = groups, enforcement = enf, references = refs, layout = lay, base = base)
}

# ============================================================================
# Reading the masters and the deep dives
# ============================================================================

#' A collector for findings
#' @keywords internal
#' @noRd
.dw_reg_collector <- function() {
	col <- new.env(parent = emptyenv())
	col$items <- vector("list", 64L)
	col$n <- 0L
	col
}

#' Add a finding to a collector
#' @keywords internal
#' @noRd
.dw_reg_add <- function(col, kind, message, sector = NA_character_, indicator = NA_character_,
                        field = NA_character_, file = NA_character_, line = NA_integer_) {
	n <- col$n + 1L
	if (n > length(col$items)) length(col$items) <- 2L * length(col$items)
	col$items[[n]] <- list(kind = kind, sector = as.character(sector), indicator = as.character(indicator),
	                       field = as.character(field), file = as.character(file),
	                       line = as.integer(line), message = message)
	col$n <- n
	invisible(NULL)
}

#' Walk a YAML map down the schema's field paths
#'
#' @param x A map: an indicator's entry, a master's defaults or top level, or
#'   a deep dive.
#' @param sch The schema.
#' @return `list(leaves, bad)`: `leaves` maps each field path found to
#'   `list(value)` (so that a `~` is kept, as `NULL`); `bad` lists the paths
#'   that are not fields (`what = "unknown"`), or that hold fields but were
#'   given a value (`what = "group"`).
#' @keywords internal
#' @noRd
.dw_reg_flatten <- function(x, sch) {
	leaves <- list()
	bad <- list()
	walk <- function(x, prefix) {
		for (k in names(x)) {
			p <- if (nzchar(prefix)) paste0(prefix, ".", k) else k
			v <- x[[k]]
			if (p %in% sch$paths) {
				leaves[[p]] <<- list(v)
			} else if (p %in% sch$groups) {
				if (is.null(v)) next
				if (.dw_reg_is_map(v)) walk(v, p) else bad[[length(bad) + 1L]] <<- list(path = p, what = "group")
			} else {
				bad[[length(bad) + 1L]] <<- list(path = p, what = "unknown")
			}
		}
	}
	if (.dw_reg_is_map(x)) walk(x, "")
	list(leaves = leaves, bad = bad)
}

#' The value of a leaf, or `NULL`
#' @keywords internal
#' @noRd
.dw_reg_leaf <- function(leaves, p) if (is.null(leaves[[p]])) NULL else leaves[[p]][[1]]

#' Merge an indicator's value with the master's default
#'
#' A `~` (`NULL`) never erases a default: the default is kept. Two maps (a
#' label by sex) are merged key by key, the same way. Unlike
#' [utils::modifyList()], which drops a key it is given as `NULL`.
#' @keywords internal
#' @noRd
.dw_reg_merge <- function(val, def) {
	if (is.null(val)) return(def)
	if (.dw_reg_is_map(val) && .dw_reg_is_map(def)) {
		out <- def
		for (k in names(val)) if (!is.null(val[[k]])) out[[k]] <- .dw_reg_merge(val[[k]], def[[k]])
		return(out)
	}
	val
}

#' Where a field found in the wrong place belongs, in words
#'
#' @param f The field.
#' @param found Where it was found: "entry", "top", "defaults" or "deep_dive".
#' @keywords internal
#' @noRd
.dw_reg_belongs <- function(f, found, sector, code = NA_character_, lay = .dw_reg_layout_default) {
	dd <- .dw_reg_path(lay, "deep_dive", sector, if (is.na(code)) "<CODE>" else code)
	master <- .dw_reg_path(lay, "master", sector)
	if (f$file == "deep_dive") {
		return(switch(found,
			entry = sprintf("belongs in the deep dive, %s, not in the master", dd),
			sprintf("belongs in each indicator's deep dive (%s), not in the master", dd)))
	}
	if (f$scope == "sector") {
		return(sprintf("is set once for the sector, at the top of %s%s", master,
		               switch(found, entry = ", not in an indicator's entry", defaults = ", not under `defaults:`",
		                      deep_dive = ", not in a deep dive", "")))
	}
	switch(found,
		deep_dive = sprintf("belongs in the sector master, in the indicator's entry in %s, not in its deep dive", master),
		"is set for each indicator: in its entry under `indicators:`, or for all of them under `defaults:`")
}

#' Report what a flattened map has that is not where it should be
#'
#' @param fl The result of `.dw_reg_flatten()`.
#' @param ok A function of a field: may it be read here?
#' @param found Where the map is, for `.dw_reg_belongs()`.
#' @param keys_of A function of a path: the key path of its line.
#' @return The leaves that may be read here.
#' @keywords internal
#' @noRd
.dw_reg_place <- function(fl, sch, col, ok, found, sector, code, file, lines, keys_of) {
	pre <- if (is.na(code)) "" else paste0(code, ": ")
	for (b in fl$bad) {
		seg <- strsplit(b$path, ".", fixed = TRUE)[[1]]
		if (b$what == "group") {
			kids <- unique(vapply(Filter(function(f) startsWith(f$path, paste0(b$path, ".")), sch$fields),
			                      function(f) f$seg[length(seg) + 1L], ""))
			msg <- sprintf("%s`%s` holds fields (%s), not a value; it is not read.", pre, b$path, paste(kids, collapse = ", "))
		} else {
			msg <- sprintf("%s`%s` is not a field of the schema (%s); it is not read.", pre, b$path, sch$file)
			if (found == "top" && length(seg) == 1L) {
				msg <- paste0(msg, " At its top, a sector master has its fields set once for the sector, `defaults`, `uses` and `indicators`.")
			}
		}
		.dw_reg_add(col, "register_files", msg, sector = sector, indicator = code, field = b$path,
		            file = file, line = .dw_reg_line_of(lines, keys_of(seg)))
	}
	keep <- list()
	for (p in names(fl$leaves)) {
		f <- sch$fields[[p]]
		if (ok(f)) {
			keep[[p]] <- fl$leaves[[p]]
		} else {
			.dw_reg_add(col, "register_files", sprintf("%s`%s` %s; it is not read here.", pre, p, .dw_reg_belongs(f, found, sector, code, sch$layout)),
			            sector = sector, indicator = code, field = p, file = file, line = .dw_reg_line_of(lines, keys_of(f$seg)))
		}
	}
	keep
}

#' Read every sector master
#'
#' @return A list: `sectors` (per sector: its file, lines, whether it was
#'   read, its sector-wide leaves, its defaults, its `uses` and its codes),
#'   `entries` (per registered code: its sector, file and own leaves),
#'   `unregistered` (codes in two masters) and `uses`.
#' @keywords internal
#' @noRd
.dw_reg_read_masters <- function(dir, sch, col) {
	lay <- sch$layout
	yamls <- .dw_reg_find(dir, lay$master, ext = ".yaml", ignore_case = TRUE)
	for (f in yamls$rel) {
		.dw_reg_add(col, "register_files", sprintf("%s is named .yaml; the register reads .yml files only, so it is not read.", f), file = f)
	}
	# A sector whose name starts with _ is not one: register/_schema.yml, and any other file kept beside the masters.
	masters <- .dw_reg_find(dir, lay$master)
	masters <- masters[!startsWith(masters$sector, "_"), , drop = FALSE]
	sectors <- list()
	entries <- list()
	is_master_ind <- function(f) f$file == "master" && f$scope == "indicator"
	for (i in seq_len(nrow(masters))) {
		sector <- masters$sector[i]
		rel <- masters$rel[i]
		y <- .dw_reg_yaml(file.path(dir, rel))
		info <- list(sector = sector, file = rel, lines = y$lines, ok = FALSE, top = list(),
		             defaults = list(), uses = character(0), codes = character(0))
		if (!y$ok) {
			.dw_reg_add(col, "register_files", sprintf("%s does not parse: %s. The file is skipped, so its indicators are not registered.", rel, y$why),
			            sector = sector, file = rel, line = y$line)
			sectors[[sector]] <- info
			next
		}
		v <- y$value
		if (is.null(v)) v <- stats::setNames(list(), character(0))
		if (!.dw_reg_is_map(v)) {
			.dw_reg_add(col, "register_files", sprintf("%s is not a map of keys (its sector-wide fields, defaults, uses, indicators). The file is skipped, so its indicators are not registered.", rel),
			            sector = sector, file = rel, line = 1L)
			sectors[[sector]] <- info
			next
		}
		info$ok <- TRUE
		lines <- y$lines
		# The sector-wide fields, at the top
		top <- v[setdiff(names(v), .dw_reg_master_keys)]
		info$top <- .dw_reg_place(.dw_reg_flatten(top, sch), sch, col,
		                          ok = function(f) f$file == "master" && f$scope == "sector", found = "top",
		                          sector = sector, code = NA_character_, file = rel, lines = lines,
		                          keys_of = function(seg) seg)
		# defaults: the master's fields, for every indicator
		dv <- v[["defaults"]]
		if (!is.null(dv)) {
			if (!.dw_reg_is_map(dv)) {
				.dw_reg_add(col, "register_files", sprintf("`defaults` must be a map of fields, such as production: {output: dw_xx.csv}; no default applies."),
				            sector = sector, field = "defaults", file = rel, line = .dw_reg_line_of(lines, "defaults"))
			} else {
				info$defaults <- .dw_reg_place(.dw_reg_flatten(dv, sch), sch, col, ok = is_master_ind, found = "defaults",
				                               sector = sector, code = NA_character_, file = rel, lines = lines,
				                               keys_of = function(seg) c("defaults", seg))
			}
		}
		# uses: codes the sector reads as inputs
		u <- v[["uses"]]
		if (!is.null(u)) {
			if (is.atomic(u)) {
				u <- trimws(as.character(u))
				info$uses <- u[nzchar(u)]
			} else {
				.dw_reg_add(col, "register_files", "`uses` must be a list of codes, such as [DM_POP_TOT]; it is not read.",
				            sector = sector, field = "uses", file = rel, line = .dw_reg_line_of(lines, "uses"))
			}
		}
		# indicators
		ind <- v[["indicators"]]
		if (!is.null(ind) && !.dw_reg_is_map(ind)) {
			.dw_reg_add(col, "register_files", "`indicators` must be a map of codes, each with its entry; no indicator of this master is registered.",
			            sector = sector, field = "indicators", file = rel, line = .dw_reg_line_of(lines, "indicators"))
			ind <- NULL
		}
		for (code in names(ind)) {
			ev <- ind[[code]]
			entry <- list(code = code, sector = sector, file = rel, own = list(),
			              deep = list(), deep_file = NA_character_, deep_lines = character(0))
			if (!is.null(ev) && !.dw_reg_is_map(ev)) {
				.dw_reg_add(col, "register_files", sprintf("%s: its entry is not a map of fields; only the defaults apply to it.", code),
				            sector = sector, indicator = code, file = rel, line = .dw_reg_line_of(lines, c("indicators", code)))
			} else if (!is.null(ev)) {
				entry$own <- .dw_reg_place(.dw_reg_flatten(ev, sch), sch, col, ok = is_master_ind, found = "entry",
				                           sector = sector, code = code, file = rel, lines = lines,
				                           keys_of = function(seg) c("indicators", code, seg))
			}
			entries[[length(entries) + 1L]] <- entry
			info$codes <- c(info$codes, code)
		}
		sectors[[sector]] <- info
	}
	# A code in two masters is registered in neither until one entry goes.
	codes <- vapply(entries, function(e) e$code, "")
	dup <- sort(unique(codes[duplicated(codes)]), method = "radix")
	for (cd in dup) {
		mine <- entries[codes == cd]
		where <- vapply(mine, function(e) e$file, "")
		for (e in mine) {
			.dw_reg_add(col, "register_files",
			            sprintf("%s is in more than one sector master (%s); it is not registered until it is in one only.",
			                    cd, paste(where, collapse = ", ")),
			            sector = e$sector, indicator = cd, file = e$file,
			            line = .dw_reg_line_of(sectors[[e$sector]]$lines, c("indicators", cd)))
		}
	}
	unreg <- if (length(dup)) {
		data.frame(sector = vapply(entries[codes %in% dup], function(e) e$sector, ""),
		           indicator = codes[codes %in% dup], why = "in more than one sector master", stringsAsFactors = FALSE)
	} else {
		data.frame(sector = character(0), indicator = character(0), why = character(0), stringsAsFactors = FALSE)
	}
	entries <- entries[!codes %in% dup]
	names(entries) <- codes[!codes %in% dup]
	# Codes name the deep-dive files: Windows file names, one case each.
	reg_codes <- sort(names(entries), method = "radix")
	for (cd in reg_codes) {
		if (!grepl("^[A-Za-z0-9_-]{1,46}$", cd)) {
			e <- entries[[cd]]
			.dw_reg_add(col, "register_files",
			            sprintf("%s is not a valid code: a code uses only A-Z, a-z, 0-9, _ and -, at most 46 characters, so that it can name its deep-dive file on Windows.", cd),
			            sector = e$sector, indicator = cd, file = e$file,
			            line = .dw_reg_line_of(sectors[[e$sector]]$lines, c("indicators", cd)))
		}
	}
	low <- tolower(reg_codes)
	for (lc in unique(low[duplicated(low)])) {
		same <- reg_codes[low == lc]
		for (cd in same) {
			e <- entries[[cd]]
			.dw_reg_add(col, "register_files",
			            sprintf("%s and %s differ only by case; on Windows their deep dives would be one file.", cd,
			                    paste(setdiff(same, cd), collapse = ", ")),
			            sector = e$sector, indicator = cd, file = e$file,
			            line = .dw_reg_line_of(sectors[[e$sector]]$lines, c("indicators", cd)))
		}
	}
	uses_s <- unlist(lapply(sectors, function(s) rep(s$sector, length(s$uses))), use.names = FALSE)
	uses_c <- unlist(lapply(sectors, function(s) s$uses), use.names = FALSE)
	uses <- data.frame(sector = as.character(uses_s), indicator = as.character(uses_c), stringsAsFactors = FALSE)
	list(sectors = sectors, entries = entries, unregistered = unreg, uses = uses)
}

#' Read every deep dive, into the entries of the codes they belong to
#' @keywords internal
#' @noRd
.dw_reg_read_deep_dives <- function(dir, sch, rd, col) {
	lay <- sch$layout
	yamls <- .dw_reg_find(dir, lay$deep_dive, ext = ".yaml", ignore_case = TRUE)
	for (i in seq_len(nrow(yamls))) {
		.dw_reg_add(col, "register_files", sprintf("%s is named .yaml; the register reads .yml files only, so it is not read.", yamls$rel[i]),
		            sector = yamls$sector[i], file = yamls$rel[i])
	}
	dives <- .dw_reg_find(dir, lay$deep_dive)
	# A layout can have a path that fits both templates, for some sector's name: such a file is the master
	both <- dives$rel %in% vapply(rd$sectors, function(s) s$file, "")
	for (f in dives$rel[both]) {
		.dw_reg_add(col, "register_files",
		            sprintf("%s is a sector master, and its path fits the layout's `deep_dive` too; it is read as the master only. Change `layout:` in %s so that no path fits both.",
		                    f, sch$file), file = f)
	}
	dives <- dives[!both, , drop = FALSE]
	for (s in unique(dives$sector)) {
		mine <- dives[dives$sector == s, , drop = FALSE]
		info <- rd$sectors[[s]]
		if (is.null(info)) {
			.dw_reg_add(col, "register_files",
			            sprintf("%s holds %d deep dive(s), but there is no sector master %s; they are not read.",
			                    .dw_reg_folder(lay, "deep_dive", s), nrow(mine), .dw_reg_path(lay, "master", s)),
			            sector = s, file = .dw_reg_folder(lay, "deep_dive", s))
			next
		}
		if (!isTRUE(info$ok)) next  # the master's own finding covers its deep dives
		for (j in seq_len(nrow(mine))) {
			code <- mine$code[j]
			rel <- mine$rel[j]
			e <- rd$entries[[code]]
			if (is.null(e) || e$sector != s) {
				if (code %in% rd$unregistered$indicator[rd$unregistered$sector == s]) next
				.dw_reg_add(col, "register_files",
				            sprintf("%s: the deep dive's code is not in the sector master %s; the file is not read.", code, info$file),
				            sector = s, indicator = code, file = rel)
				next
			}
			y <- .dw_reg_yaml(file.path(dir, rel))
			if (!y$ok) {
				.dw_reg_add(col, "register_files", sprintf("%s does not parse: %s. The file is skipped, so the indicator has no deep-dive values.", rel, y$why),
				            sector = s, indicator = code, file = rel, line = y$line)
				next
			}
			v <- y$value
			if (is.null(v)) v <- stats::setNames(list(), character(0))
			if (!.dw_reg_is_map(v)) {
				.dw_reg_add(col, "register_files", sprintf("%s is not a map of sections (such as metadata, rbm, flags); the file is skipped.", rel),
				            sector = s, indicator = code, file = rel, line = 1L)
				next
			}
			lines <- y$lines
			e$deep <- .dw_reg_place(.dw_reg_flatten(v, sch), sch, col, ok = function(f) f$file == "deep_dive",
			                        found = "deep_dive", sector = s, code = code, file = rel, lines = lines,
			                        keys_of = function(seg) seg)
			e$deep_file <- rel
			e$deep_lines <- lines
			rd$entries[[code]] <- e
		}
	}
	rd
}

# ============================================================================
# Types, the merged register, and the checks on it
# ============================================================================

#' Read a value with its field's type
#'
#' @return `list(value)`: the typed value, or `NULL` when it is not set; with
#'   `problem` (words for the finding) when the value cannot take the type.
#' @keywords internal
#' @noRd
.dw_reg_type <- function(v, f) {
	if (is.null(v)) return(list(value = NULL))
	if (f$type == "string_or_by_sex") {
		if (.dw_reg_is_scalar(v)) {
			s <- trimws(as.character(v))
			return(list(value = if (nzchar(s) && !is.na(s)) s else NULL))
		}
		if (!.dw_reg_is_map(v)) return(list(value = NULL, problem = "is a list; a label is one text, or a map by sex ({_T: ..., F: ..., M: ...})"))
		odd <- setdiff(names(v), .dw_reg_sexes)
		if (length(odd)) {
			return(list(value = NULL, problem = sprintf("has the key(s) %s; a label by sex takes _T, F and M",
			                                            paste(odd, collapse = ", "))))
		}
		out <- character(0)
		for (k in .dw_reg_sexes) {
			x <- v[[k]]
			if (is.null(x)) next
			if (!.dw_reg_is_scalar(x)) return(list(value = NULL, problem = sprintf("has %s that is not one text", k)))
			s <- trimws(as.character(x))
			if (nzchar(s)) out[[k]] <- s
		}
		return(list(value = if (length(out)) out else NULL))
	}
	if (!.dw_reg_is_scalar(v)) return(list(value = NULL, problem = sprintf("is %s, not one value", .dw_reg_show(v))))
	s <- trimws(as.character(v))
	if (is.na(s) || !nzchar(s)) return(list(value = NULL))
	switch(f$type,
		logical = {
			l <- .dw_reg_logical(s)
			if (is.na(l)) list(value = NULL, problem = sprintf("is \"%s\", which does not read as true or false", s)) else list(value = l)
		},
		integer = {
			i <- if (grepl("^[+-]?[0-9]+$", s)) suppressWarnings(as.integer(s)) else NA_integer_
			if (is.na(i)) list(value = NULL, problem = sprintf("is \"%s\", which is not a whole number", s)) else list(value = i)
		},
		date = {
			ok <- grepl("^[0-9]{4}-[0-9]{2}-[0-9]{2}$", s) && !is.na(as.Date(s, format = "%Y-%m-%d", optional = TRUE))
			if (!ok) list(value = NULL, problem = sprintf("is \"%s\", which is not a date written YYYY-MM-DD", s)) else list(value = s)
		},
		list(value = s))
}

#' Is each value of a register column set?
#' @keywords internal
#' @noRd
.dw_reg_filled <- function(x) {
	if (is.list(x)) return(vapply(x, function(e) !(length(e) == 1L && is.na(e)), logical(1)))
	!is.na(x)
}

#' A register column from a list of typed values
#' @keywords internal
#' @noRd
.dw_reg_column <- function(vals, type) {
	switch(type,
		logical = vapply(vals, function(x) if (is.null(x)) NA else x, NA),
		integer = vapply(vals, function(x) if (is.null(x)) NA_integer_ else x, NA_integer_),
		string_or_by_sex = I(lapply(vals, function(x) if (is.null(x)) NA_character_ else x)),
		vapply(vals, function(x) if (is.null(x)) NA_character_ else x, NA_character_))
}

#' Merge the defaults, type every value, and check allowed values
#'
#' @return The register: one row per registered code, sorted, with
#'   `indicator`, `sector`, a column per field (named by its path),
#'   `source_file` and `deep_dive`.
#' @keywords internal
#' @noRd
.dw_reg_build <- function(sch, rd, col) {
	codes <- sort(names(rd$entries), method = "radix")
	n <- length(codes)
	bad_value <- function(code, sector, p, file, line, problem) {
		pre <- if (is.na(code)) "" else paste0(code, ": ")
		.dw_reg_add(col, "allowed_values", sprintf("%s`%s` %s; it is not read.", pre, p, problem),
		            sector = sector, indicator = code, field = p, file = file, line = line)
	}
	not_allowed <- function(code, sector, p, value, f, file, line) {
		pre <- if (is.na(code)) "" else paste0(code, ": ")
		out <- value[!value %in% f$values]
		.dw_reg_add(col, "allowed_values",
		            sprintf("%s`%s` is %s, which is not one of the allowed values: %s.", pre, p,
		                    paste(sprintf("\"%s\"", out), collapse = ", "), paste(f$values, collapse = ", ")),
		            sector = sector, indicator = code, field = p, file = file, line = line)
	}
	# The sector-wide fields, once per sector
	sector_vals <- list()
	for (s in names(rd$sectors)) {
		info <- rd$sectors[[s]]
		sector_vals[[s]] <- list()
		if (!isTRUE(info$ok)) next
		for (p in sch$paths) {
			f <- sch$fields[[p]]
			if (f$scope != "sector") next
			line <- .dw_reg_line_of(info$lines, f$seg)
			tv <- .dw_reg_type(.dw_reg_leaf(info$top, p), f)
			if (!is.null(tv$problem)) bad_value(NA_character_, s, p, info$file, line, tv$problem)
			else if (!is.null(tv$value) && length(f$values) && !all(tv$value %in% f$values)) not_allowed(NA_character_, s, p, tv$value, f, info$file, line)
			sector_vals[[s]][p] <- list(tv$value)
		}
	}
	cols <- list(indicator = codes,
	             sector = vapply(codes, function(cd) rd$entries[[cd]]$sector, "", USE.NAMES = FALSE))
	for (p in sch$paths) {
		f <- sch$fields[[p]]
		vals <- vector("list", n)
		for (i in seq_len(n)) {
			e <- rd$entries[[codes[i]]]
			info <- rd$sectors[[e$sector]]
			if (f$scope == "sector") {
				vals[i] <- list(sector_vals[[e$sector]][[p]])
				next
			}
			if (f$file == "master") {
				own <- .dw_reg_leaf(e$own, p)
				raw <- .dw_reg_merge(own, .dw_reg_leaf(info$defaults, p))
				file <- info$file
				keys <- if (is.null(own)) c("defaults", f$seg) else c("indicators", e$code, f$seg)
				lines <- info$lines
			} else {
				raw <- .dw_reg_leaf(e$deep, p)
				file <- e$deep_file
				keys <- f$seg
				lines <- e$deep_lines
			}
			tv <- .dw_reg_type(raw, f)
			if (!is.null(tv$problem)) {
				bad_value(e$code, e$sector, p, file, .dw_reg_line_of(lines, keys), tv$problem)
			} else if (!is.null(tv$value) && length(f$values) && !all(tv$value %in% f$values)) {
				not_allowed(e$code, e$sector, p, tv$value, f, file, .dw_reg_line_of(lines, keys))
			}
			vals[i] <- list(tv$value)
		}
		cols[[p]] <- .dw_reg_column(vals, f$type)
	}
	cols[["source_file"]] <- vapply(codes, function(cd) rd$entries[[cd]]$file, "", USE.NAMES = FALSE)
	cols[["deep_dive"]] <- vapply(codes, function(cd) rd$entries[[cd]]$deep_file, "", USE.NAMES = FALSE)
	.dw_reg_df(cols, n)
}

#' Does a sector meet a named condition?
#'
#' `sector_has_domains`: for a sector the run plan lists, the plan gives it
#' `domains:` (for running, the plan wins); for a sector it does not list,
#' or with no plan, at least one of its indicators has a `domain` in the
#' register.
#'
#' @param plan `NULL`, or the run plan, with `domains`: each sector's
#'   domains.
#' @keywords internal
#' @noRd
.dw_reg_condition <- function(cond, sector, reg, plan = NULL) {
	switch(cond,
		sector_has_domains = if (sector %in% names(plan$domains)) length(plan$domains[[sector]]) > 0L
			else "domain" %in% names(reg) && any(!is.na(reg$domain[reg$sector == sector])),
		FALSE)
}

#' required_fields: a required field that is not set after the defaults
#'
#' A `required_if` field is required where its condition holds
#' (`.dw_reg_condition()`, with the run plan when there is one).
#' @keywords internal
#' @noRd
.dw_reg_check_required <- function(sch, reg, rd, col, plan = NULL) {
	for (p in sch$paths) {
		f <- sch$fields[[p]]
		if (!f$required && is.na(f$required_if)) next
		need <- function(s) f$required || .dw_reg_condition(f$required_if, s, reg, plan)
		why <- if (f$required) "required" else sprintf("required when %s", gsub("_", " ", f$required_if))
		if (f$scope == "sector") {
			for (s in sort(names(rd$sectors), method = "radix")) {
				info <- rd$sectors[[s]]
				if (!isTRUE(info$ok) || !need(s)) next
				rows <- reg$sector == s
				set <- if (any(rows)) any(.dw_reg_filled(reg[[p]][rows])) else !is.null(.dw_reg_leaf(info$top, p))
				if (!set) {
					.dw_reg_add(col, "required_fields", sprintf("`%s` is %s, once for the sector, and is not set.", p, why),
					            sector = s, field = p, file = info$file, line = .dw_reg_line_of(info$lines, f$seg))
				}
			}
			next
		}
		filled <- .dw_reg_filled(reg[[p]])
		for (i in which(!filled)) {
			s <- reg$sector[i]
			if (!need(s)) next
			code <- reg$indicator[i]
			if (f$file == "master") {
				file <- reg$source_file[i]
				line <- .dw_reg_line_of(rd$sectors[[s]]$lines, c("indicators", code))
				tail <- " (after the master's defaults)"
			} else {
				file <- if (is.na(reg$deep_dive[i])) .dw_reg_path(sch$layout, "deep_dive", s, code) else reg$deep_dive[i]
				line <- NA_integer_
				tail <- if (is.na(reg$deep_dive[i])) " (the indicator has no deep dive yet)" else ""
			}
			.dw_reg_add(col, "required_fields", sprintf("%s: `%s` is %s and is not set%s.", code, p, why, tail),
			            sector = s, indicator = code, field = p, file = file, line = line)
		}
	}
	invisible(NULL)
}

#' codelist: the register against the codelist and the pending list
#'
#' Uses the references named `codelist` and `pending`, when the schema has
#' them.
#' @keywords internal
#' @noRd
.dw_reg_check_codelist <- function(sch, reg, rd, col) {
	cl <- sch$references[["codelist"]]
	pend <- sch$references[["pending"]]
	at <- function(i) list(sector = reg$sector[i], indicator = reg$indicator[i], field = "status", file = reg$source_file[i],
	                       line = .dw_reg_line_of(rd$sectors[[reg$sector[i]]]$lines, c("indicators", reg$indicator[i])))
	add <- function(msg, w) .dw_reg_add(col, "codelist", msg, sector = w$sector, indicator = w$indicator,
	                                    field = w$field, file = w$file, line = w$line)
	in_cl <- if (is.null(cl)) rep(NA, nrow(reg)) else reg$indicator %in% cl$table[[cl$key]]
	for (i in seq_len(nrow(reg))) {
		st <- reg$status[i]
		code <- reg$indicator[i]
		if (is.na(st)) next
		if (!is.null(cl) && st == "active" && !in_cl[i]) {
			add(sprintf("%s is active, but it is not in the codelist (%s).", code, cl$file), at(i))
		}
		if (st == "pending" && is.na(reg$name[i])) {
			w <- at(i); w$field <- "name"
			add(sprintf("%s is pending, but it has no `name`: a pending code's entry is its request, and the request needs the proposed name.", code), w)
		}
		if (!is.null(cl) && st == "pending" && in_cl[i]) {
			add(sprintf("%s is pending, and it is now in the codelist (%s): it can become active.", code, cl$file), at(i))
		}
	}
	if (!is.null(pend)) {
		pc <- pend$table[[pend$key]]
		for (code in sort(unique(pc[nzchar(pc)]), method = "radix")) {
			if (code %in% rd$unregistered$indicator) next
			j <- match(code, reg$indicator)
			if (is.na(j)) {
				.dw_reg_add(col, "codelist", sprintf("%s is in the pending list (%s), but it is not in the register.", code, pend$file),
				            indicator = code, file = pend$file)
			} else if (!identical(reg$status[j], "pending")) {
				add(sprintf("%s is in the pending list (%s), but the register has it as %s.", code, pend$file,
				            if (is.na(reg$status[j])) "having no status" else reg$status[j]), at(j))
			}
		}
	}
	invisible(NULL)
}

#' A typed register value as text
#' @keywords internal
#' @noRd
.dw_reg_as_text <- function(x) {
	if (is.null(x) || (length(x) == 1L && is.na(x))) return("")
	if (is.logical(x)) return(if (isTRUE(x)) "true" else "false")
	if (!is.null(names(x))) return(paste(sprintf("%s: %s", names(x), x), collapse = "; "))
	as.character(x)
}

#' Are a register value and a published value the same?
#'
#' As booleans or numbers when the field's type says so and both read that
#' way; otherwise as text, ignoring differences of white space only.
#' @keywords internal
#' @noRd
.dw_reg_same <- function(rv, tv, type) {
	if (type == "logical") {
		a <- .dw_reg_logical(rv)
		b <- .dw_reg_logical(tv, numeric = TRUE)
		if (!is.na(a) && !is.na(b)) return(a == b)
	}
	if (type == "integer") {
		a <- suppressWarnings(as.numeric(rv))
		b <- suppressWarnings(as.numeric(tv))
		if (!is.na(a) && !is.na(b)) return(a == b)
	}
	identical(.dw_reg_norm(rv), .dw_reg_norm(tv))
}

#' The line of a field's value for a code: in its entry, its master's
#' defaults or its deep dive; else the line of its entry
#' @keywords internal
#' @noRd
.dw_reg_field_line <- function(rd, code, f) {
	e <- rd$entries[[code]]
	if (is.null(e)) return(NA_integer_)
	if (f$file == "deep_dive") return(.dw_reg_line_of(e$deep_lines, f$seg))
	info <- rd$sectors[[e$sector]]
	if (f$scope == "sector") return(.dw_reg_line_of(info$lines, f$seg))
	if (!is.null(e$own[[f$path]])) return(.dw_reg_line_of(info$lines, c("indicators", code, f$seg)))
	if (!is.null(info$defaults[[f$path]])) return(.dw_reg_line_of(info$lines, c("defaults", f$seg)))
	.dw_reg_line_of(info$lines, c("indicators", code))
}

#' downstream: each field against its `compare` reference
#'
#' Every registered code is compared on every field that has a `compare`; a
#' code a reference does not have counts as empty there, unless it is
#' `pending` (not published yet), when it is not compared. A published text
#' that ends in "..." is cut short: a finding of its own, and no difference
#' when the register's text starts with what is left of it.
#'
#' @return `differences`, the differences table: one row per difference,
#'   sorted by code, then by the schema's order of fields; and `all`, the same
#'   order with one row per code and compared field, whatever the result
#'   (`RESULT`: `same`, `differs`, `register only`, `target only`, `not set`
#'   in either, `cut short`, or `not published` for a pending code the
#'   reference does not have).
#' @keywords internal
#' @noRd
.dw_reg_downstream <- function(sch, reg, rd, col) {
	cut_rx <- "(\\.\\.\\.|\u2026)$"
	cmp <- Filter(function(f) length(f$compare) > 0L, sch$fields)
	rows <- list()
	every <- list()
	for (i in seq_len(nrow(reg))) {
		code <- reg$indicator[i]
		s <- reg$sector[i]
		for (f in cmp) {
			x <- reg[[f$path]]
			rv <- .dw_reg_as_text(if (is.list(x)) x[[i]] else x[i])
			file <- if (f$file == "master") reg$source_file[i] else if (is.na(reg$deep_dive[i])) .dw_reg_path(sch$layout, "deep_dive", s, code) else reg$deep_dive[i]
			for (target in f$compare) {
				rc <- .dw_reg_ref_col(target)
				ref <- sch$references[[rc[1]]]
				j <- match(code, ref$table[[ref$key]])
				# A pending code is not published yet: no copy to compare with.
				seen <- function(tv, result) every[[length(every) + 1L]] <<- c(code, s, f$path, paste(rc, collapse = "."), rv, tv, result)
				if (is.na(j) && identical(reg$status[i], "pending")) { seen("", "not published"); next }
				tv <- if (is.na(j)) "" else ref$table[[rc[2]]][j]
				where <- sprintf("%s.%s", rc[1], rc[2])
				add <- function(msg) .dw_reg_add(col, "downstream", msg, sector = s, indicator = code, field = f$path,
				                                 file = file, line = .dw_reg_field_line(rd, code, f))
				if (nzchar(tv) && grepl(cut_rx, tv)) {
					add(sprintf("%s: %s is cut short (it ends in \"...\"); refresh %s with the full texts before comparing `%s` with it.",
					            code, where, ref$file, f$path))
					stem <- .dw_reg_norm(sub(cut_rx, "", tv))
					if (nzchar(rv) && startsWith(.dw_reg_norm(rv), stem)) { seen(tv, "cut short"); next }
				}
				if (.dw_reg_same(rv, tv, f$type)) { seen(tv, if (nzchar(rv)) "same" else "not set"); next }
				dif <- if (!nzchar(rv)) "target only" else if (!nzchar(tv)) "register only" else "differs"
				seen(tv, dif)
				add(switch(dif,
					"target only" = sprintf("%s: %s has a value, and the register's `%s` is not set.", code, where, f$path),
					"register only" = sprintf("%s: `%s` is set in the register, and %s has no value%s.", code, f$path, where,
					                          if (is.na(j)) sprintf(" (%s does not have the code)", ref$file) else ""),
					sprintf("%s: `%s` differs from %s.", code, f$path, where)))
				rows[[length(rows) + 1L]] <- c(code, s, f$path, rc[1], rv, tv, dif)
			}
		}
	}
	table_of <- function(rows, cols) {
		out <- stats::setNames(rep(list(character(0)), length(cols)), cols)
		if (length(rows)) {
			m <- do.call(rbind, rows)
			for (k in seq_along(out)) out[[k]] <- unname(m[, k])
		}
		.dw_reg_df(out, length(rows))
	}
	cols <- c("INDICATOR", "SECTOR", "FIELD", "TARGET", "REGISTER_VALUE", "TARGET_VALUE")
	list(differences = table_of(rows, c(cols, "DIFFERENCE")), all = table_of(every, c(cols, "RESULT")))
}

#' The comparison tables, one for each sector whose master was read
#'
#' @param sch,rd The schema and the masters, as read.
#' @param all The `all` table of [.dw_reg_downstream()].
#' @return The tables as CSV text, named by their paths in the metadata
#'   folder; none when the layout has no `compare`.
#' @keywords internal
#' @noRd
.dw_reg_compare_tables <- function(sch, rd, all) {
	if (is.null(sch$layout$compare)) return(list())
	secs <- names(rd$sectors)[vapply(rd$sectors, function(s) isTRUE(s$ok), NA)]
	out <- lapply(secs, function(s) {
		tab <- all[all$SECTOR == s, .dw_reg_compare_cols, drop = FALSE]
		rownames(tab) <- NULL
		.dw_reg_csv(tab)
	})
	stats::setNames(out, vapply(secs, function(s) .dw_reg_path(sch$layout, "compare", s), ""))
}

#' plan_register: the register against the run plan
#'
#' Made when `dw_run()` reads the register with its plan (#462, plan section
#' 3.9). For running, the plan wins; these findings say where the two
#' disagree:
#' * a code the plan lists as a per-indicator script under another sector,
#'   or another domain, than the register gives it (a code whose register
#'   entry sets no domain is not compared on its domain);
#' * an `active` code that no node of the plan makes: the plan has no node
#'   for its sector, or the code is not a per-indicator script and neither
#'   its domain's node nor its sector's node has `steps`;
#' * a code whose `domain` is not a domain of its sector in the plan;
#' * one output file listed by two nodes of the plan: many indicators may
#'   share a file, but two nodes never write the same one.
#' Retired codes are left out, and a pending code needs no node yet.
#'
#' @param reg The register.
#' @param rd The masters, as read.
#' @param col The findings collector.
#' @param plan The plan, as `dw_run()` gives it: `file` (as the findings name
#'   it), `lines`, `domains` (each sector's domains) and `nodes` (each with
#'   `id`, `sector`, `domain`, `steps` (logical), `codes`, its per-indicator
#'   codes, and `outputs`).
#' @keywords internal
#' @noRd
.dw_reg_check_plan <- function(reg, rd, col, plan) {
	nodes <- plan$nodes
	ids <- vapply(nodes, function(n) n$id, "")
	# The value of `key:` on each line of the plan, comments aside
	vals_of <- function(key) {
		ln <- sub("#.*$", "", plan$lines)
		m <- regexpr(paste0(key, ":[[:space:]]*[^,}[:space:]]+"), ln)
		v <- rep(NA_character_, length(ln))
		v[m > 0] <- gsub("[\"']", "", sub(paste0("^", key, ":[[:space:]]*"), "", regmatches(ln, m)))
		v
	}
	code_vals <- vals_of("code")
	out_vals <- vals_of("output")
	at <- integer(0)
	for (i in seq_along(nodes)) at[nodes[[i]]$codes] <- i
	master_line <- function(s, cd) .dw_reg_line_of(rd$sectors[[s]]$lines, c("indicators", cd))
	has_dom <- "domain" %in% names(reg)
	for (i in seq_len(nrow(reg))) {
		s <- reg$sector[i]
		cd <- reg$indicator[i]
		st <- as.character(reg$status[i])
		dm <- if (has_dom) as.character(reg$domain[i]) else NA_character_
		file <- reg$source_file[i]
		k <- if (cd %in% names(at)) at[[cd]] else NA_integer_
		if (!is.na(k)) {
			n <- nodes[[k]]
			if (!identical(s, n$sector) || (!is.na(dm) && !identical(dm, n$domain))) {
				.dw_reg_add(col, "plan_register",
				            sprintf("%s: the plan lists it under %s, the register under %s; the run follows the plan.",
				                    cd, n$id, if (is.na(dm)) s else paste0(s, "/", dm)),
				            sector = s, indicator = cd, file = plan$file, line = which(code_vals == cd)[1])
			}
			next
		}
		if (identical(st, "retired")) next
		if (!s %in% names(plan$domains)) {
			if (identical(st, "active")) {
				.dw_reg_add(col, "plan_register",
				            sprintf("%s is active, but the plan has no sector %s, so no node of the plan makes it.", cd, s),
				            sector = s, indicator = cd, file = file, line = master_line(s, cd))
			}
			next
		}
		doms <- plan$domains[[s]]
		if (!is.na(dm) && !dm %in% doms) {
			.dw_reg_add(col, "plan_register",
			            sprintf("%s: its domain %s is not a domain of %s in the plan (%s).", cd, dm, s,
			                    if (length(doms)) sprintf("%s's domains: %s", s, paste(doms, collapse = ", "))
			                    else sprintf("the plan gives %s no domains", s)),
			            sector = s, indicator = cd, field = "domain", file = file, line = master_line(s, cd))
			next
		}
		path <- intersect(c(if (!is.na(dm)) paste0(s, "/", dm), s), ids)
		if (identical(st, "active") && !any(vapply(nodes[match(path, ids)], function(n) isTRUE(n$steps), NA))) {
			.dw_reg_add(col, "plan_register",
			            sprintf("%s is active, but no node of the plan makes it: it is not a per-indicator script, and %s.", cd,
			                    if (length(path) > 1L) sprintf("neither %s nor %s has steps", path[1], path[2])
			                    else sprintf("%s has no steps", path)),
			            sector = s, indicator = cd, file = file, line = master_line(s, cd))
		}
	}
	outs <- unlist(lapply(nodes, function(n) n$outputs), use.names = FALSE)
	owner <- unlist(lapply(nodes, function(n) rep(n$id, length(n$outputs))), use.names = FALSE)
	for (o in sort(unique(outs[duplicated(outs)]), method = "radix")) {
		w <- unique(owner[outs == o])
		.dw_reg_add(col, "plan_register",
		            sprintf("%s is written by %d nodes of the plan (%s): many indicators may share a file, but two nodes never write the same one.",
		                    o, length(w), paste(w, collapse = ", ")),
		            file = plan$file, line = which(out_vals == o)[2])
	}
	invisible(NULL)
}

#' The completeness table: per sector and field, how many are filled
#' @keywords internal
#' @noRd
.dw_reg_completeness <- function(sch, reg) {
	out <- list(SECTOR = character(0), SECTION = character(0), FIELD = character(0), FILE = character(0),
	            NEED = character(0), INDICATORS = integer(0), FILLED = integer(0), SHARE = character(0))
	sectors <- sort(unique(reg$sector), method = "radix")
	rows <- list()
	for (s in sectors) {
		k <- reg$sector == s
		n <- sum(k)
		for (p in sch$paths) {
			f <- sch$fields[[p]]
			filled <- sum(.dw_reg_filled(reg[[p]])[k])
			permille <- floor(1000 * filled / n + 0.5)
			rows[[length(rows) + 1L]] <- list(
				s, if (f$file == "master") "master" else if (length(f$seg) > 1L) f$seg[1] else "deep_dive",
				p, f$file,
				if (f$required) "required" else if (!is.na(f$required_if)) paste("required_if", f$required_if)
				else if (f$expected) "expected" else "optional",
				as.integer(n), as.integer(filled), sprintf("%d.%03d", permille %/% 1000, permille %% 1000))
		}
	}
	for (k in seq_along(out)) {
		out[[k]] <- if (k %in% 6:7) vapply(rows, function(r) r[[k]], 0L) else vapply(rows, function(r) r[[k]], "")
	}
	.dw_reg_df(out, length(rows))
}

# ============================================================================
# The generated tables
# ============================================================================

#' The register as `generated/indicator_register.csv` has it
#'
#' INDICATOR, SECTOR, each field with a `csv` column in the schema's order
#' (a label by sex: the column, then `<column>_F` and `<column>_M`; one label
#' fills the column only), SOURCE_FILE and DEEP_DIVE.
#' @keywords internal
#' @noRd
.dw_reg_register_table <- function(sch, reg) {
	out <- list(INDICATOR = reg$indicator, SECTOR = reg$sector)
	blank <- function(x) { x <- as.character(x); x[is.na(x)] <- ""; x }
	for (p in sch$paths) {
		f <- sch$fields[[p]]
		if (is.na(f$csv)) next
		x <- reg[[p]]
		if (f$type == "string_or_by_sex") {
			pick <- function(k) vapply(x, function(e) {
				if (length(e) == 1L && is.na(e)) return("")
				if (is.null(names(e))) return(if (k == "_T") unname(e) else "")
				v <- unname(e[k])
				if (is.na(v)) "" else v
			}, "")
			out[[f$csv]] <- pick("_T")
			out[[paste0(f$csv, "_F")]] <- pick("F")
			out[[paste0(f$csv, "_M")]] <- pick("M")
		} else if (f$type == "logical") {
			out[[f$csv]] <- ifelse(is.na(x), "", ifelse(x, "TRUE", "FALSE"))
		} else {
			out[[f$csv]] <- blank(x)
		}
	}
	out$SOURCE_FILE <- reg$source_file
	out$DEEP_DIVE <- blank(reg$deep_dive)
	.dw_reg_df(lapply(out, as.character), nrow(reg))
}

#' A data frame as CSV text: a header, LF line ends, quotes only when needed
#' @keywords internal
#' @noRd
.dw_reg_csv <- function(df) {
	cell <- function(x) {
		x <- as.character(x)
		x[is.na(x)] <- ""
		x <- gsub("\r\n?", "\n", x)
		q <- grepl("[\",\n]", x) | grepl("^[[:space:]]|[[:space:]]$", x)
		x[q] <- paste0("\"", gsub("\"", "\"\"", x[q], fixed = TRUE), "\"")
		x
	}
	head <- paste(cell(names(df)), collapse = ",")
	body <- if (nrow(df)) do.call(paste, c(unname(lapply(df, cell)), sep = ",")) else character(0)
	paste0(paste(c(head, body), collapse = "\n"), "\n")
}

#' A JSON string
#' @keywords internal
#' @noRd
.dw_reg_json_str <- function(s) {
	s <- enc2utf8(as.character(s))
	s <- gsub("\\", "\\\\", s, fixed = TRUE)
	s <- gsub("\"", "\\\"", s, fixed = TRUE)
	s <- gsub("\n", "\\n", s, fixed = TRUE)
	s <- gsub("\r", "\\r", s, fixed = TRUE)
	s <- gsub("\t", "\\t", s, fixed = TRUE)
	for (ch in setdiff(1:31, c(9L, 10L, 13L))) s <- gsub(intToUtf8(ch), sprintf("\\u%04x", ch), s, fixed = TRUE)
	paste0("\"", s, "\"")
}

#' JSON text, two spaces an indent, keys in the order given
#'
#' A named list is an object, an unnamed list an array; an atomic value of
#' length one is a scalar, unless wrapped in [I()]; `NA` and `NULL` are null.
#' A small writer of its own, so that the bytes do not depend on a JSON
#' package's version.
#' @keywords internal
#' @noRd
.dw_reg_json <- function(x, indent = 0L) {
	pad <- strrep("  ", indent)
	pad1 <- strrep("  ", indent + 1L)
	scalar <- function(v) {
		if (is.null(v) || is.na(v)) return("null")
		if (is.logical(v)) return(if (v) "true" else "false")
		if (is.numeric(v)) return(as.character(v))
		.dw_reg_json_str(v)
	}
	if (is.list(x) && !is.null(names(x))) {
		if (!length(x)) return("{}")
		items <- vapply(seq_along(x), function(i)
			paste0(pad1, .dw_reg_json_str(names(x)[i]), ": ", .dw_reg_json(x[[i]], indent + 1L)), "")
		return(paste0("{\n", paste(items, collapse = ",\n"), "\n", pad, "}"))
	}
	if (is.list(x)) {
		if (!length(x)) return("[]")
		items <- vapply(x, function(e) paste0(pad1, .dw_reg_json(e, indent + 1L)), "")
		return(paste0("[\n", paste(items, collapse = ",\n"), "\n", pad, "]"))
	}
	if (is.null(x)) return("null")
	if (inherits(x, "AsIs") || length(x) != 1L) {
		return(paste0("[", paste(vapply(seq_along(x), function(i) scalar(unclass(x)[i]), ""), collapse = ", "), "]"))
	}
	scalar(x)
}

#' A field's description for editors
#' @keywords internal
#' @noRd
.dw_reg_json_desc <- function(f) {
	where <- if (f$file == "deep_dive") "In the deep dive." else if (f$scope == "sector") "In the sector master, once for the sector." else "In the sector master, for each indicator (or under defaults)."
	need <- if (f$required) "Required." else if (!is.na(f$required_if)) sprintf("Required when %s.", gsub("_", " ", f$required_if)) else if (f$expected) "Expected: counted in the completeness table." else "Optional."
	parts <- c(if (!is.na(f$description)) f$description, where, need,
	           if (length(f$compare)) sprintf("Published as %s.", paste(f$compare, collapse = ", ")),
	           "Leave it as ~ when it is not known.")
	paste(parts, collapse = " ")
}

#' A field as a JSON Schema property
#' @keywords internal
#' @noRd
.dw_reg_json_leaf <- function(f) {
	out <- list()
	if (!is.na(f$label)) out$title <- f$label
	out$description <- .dw_reg_json_desc(f)
	switch(f$type,
		logical = out$type <- c("boolean", "null"),
		integer = out$type <- c("integer", "null"),
		date = {
			out$type <- c("string", "null")
			out$pattern <- "^[0-9]{4}-[0-9]{2}-[0-9]{2}$"
		},
		string_or_by_sex = {
			by_sex <- list("$ref" = "#/definitions/by_sex")
			if (length(f$values)) {
				by_sex <- list(type = "object",
				               properties = stats::setNames(rep(list(list(type = c("string", "null"), enum = c(f$values, NA))), 3L), .dw_reg_sexes),
				               additionalProperties = FALSE)
				out$anyOf <- list(list(type = "string", enum = I(f$values)), list(type = "null"), by_sex)
			} else {
				out$anyOf <- list(list(type = c("string", "null")), by_sex)
			}
		},
		{
			# A plain 2.2 is a number to an editor, and the text "2.2" to the register.
			if (length(f$values)) {
				out$type <- c("string", "null")
				out$enum <- c(f$values, NA)
			} else {
				out$type <- c("string", "number", "null")
			}
		})
	out
}

#' The JSON Schema object for a set of fields, from segment `depth + 1` down
#' @keywords internal
#' @noRd
.dw_reg_json_object <- function(fields, depth, nullable = TRUE) {
	keys <- unique(vapply(fields, function(f) f$seg[depth + 1L], ""))
	props <- list()
	for (k in keys) {
		fs <- Filter(function(f) f$seg[depth + 1L] == k, fields)
		props[[k]] <- if (length(fs) == 1L && length(fs[[1]]$seg) == depth + 1L) .dw_reg_json_leaf(fs[[1]])
		              else .dw_reg_json_object(fs, depth + 1L)
	}
	list(type = if (nullable) c("object", "null") else "object", properties = props, additionalProperties = FALSE)
}

#' `generated/register.schema.json`: a JSON Schema for the register's files
#'
#' One schema for a sector master and a deep dive (draft-07, which the YAML
#' extension of VS Code reads): the master's keys at the top, the deep
#' dive's sections, and a rule that a file has one or the other. Editors use
#' it for field hints, lists of allowed values and errors as you type
#' (#462, editing stage 1). It cannot see the defaults, so it marks no field
#' required.
#' @keywords internal
#' @noRd
.dw_reg_json_schema <- function(sch) {
	fs <- unname(sch$fields)
	sector_f <- Filter(function(f) f$file == "master" && f$scope == "sector", fs)
	ind_f <- Filter(function(f) f$file == "master" && f$scope == "indicator", fs)
	deep_f <- Filter(function(f) f$file == "deep_dive", fs)
	code <- list(type = "string", pattern = "^[A-Za-z0-9_-]{1,46}$")
	props <- list()
	if (length(sector_f)) props <- .dw_reg_json_object(sector_f, 0L)$properties
	props$defaults <- list(description = "Values for every indicator of the sector, unless its entry sets its own; a ~ in an entry keeps the default.",
	                       allOf = list(list("$ref" = "#/definitions/indicator")))
	props$uses <- list(description = "Codes the sector reads as inputs (such as weights), not codes it makes.",
	                   type = c("array", "null"), items = list("$ref" = "#/definitions/code"))
	props$indicators <- list(description = "The sector's indicators: each code, with its entry.",
	                         type = c("object", "null"), propertyNames = list("$ref" = "#/definitions/code"),
	                         additionalProperties = list(anyOf = list(list("$ref" = "#/definitions/indicator"), list(type = "null"))))
	master_tops <- names(props)
	if (length(deep_f)) {
		dp <- .dw_reg_json_object(deep_f, 0L)$properties
		for (k in names(dp)) props[[k]] <- dp[[k]]
	}
	deep_tops <- setdiff(names(props), master_tops)
	ind <- if (length(ind_f)) .dw_reg_json_object(ind_f, 0L, nullable = FALSE) else list(type = "object", additionalProperties = FALSE)
	by_sex <- list(type = "object",
	               properties = stats::setNames(rep(list(list(type = c("string", "null"))), 3L), .dw_reg_sexes),
	               additionalProperties = FALSE)
	out <- list(
		"$schema" = "http://json-schema.org/draft-07/schema#",
		title = "Indicator register file",
		description = paste(sprintf("A sector master (%s) or a deep dive (%s).",
		                            .dw_reg_path(sch$layout, "master", "<sector>"), .dw_reg_path(sch$layout, "deep_dive", "<sector>", "<CODE>")),
		                    sprintf("Made from %s by dw_indicator_register(write = TRUE); do not edit.", sch$file)),
		type = "object",
		properties = props,
		additionalProperties = FALSE)
	if (length(deep_tops)) {
		out$allOf <- list(list(
			"if" = list(anyOf = lapply(master_tops, function(k) list(required = I(k)))),
			"then" = list(properties = stats::setNames(rep(list(FALSE), length(deep_tops)), deep_tops))))
	}
	out$definitions <- list(code = code, indicator = ind, by_sex = by_sex)
	paste0(.dw_reg_json(out), "\n")
}

#' generated: a committed table that does not match what the register makes
#' @param tables The tables as text, named by their paths in the metadata
#'   folder.
#' @param sch The schema. When its layout has a `compare`, a comparison table
#'   of a sector that has no master any more is reported too.
#' @param sectors Every sector with a master, read or not.
#' @keywords internal
#' @noRd
.dw_reg_check_generated <- function(dir, tables, col, sch = NULL, sectors = character(0)) {
	for (rel in names(tables)) {
		path <- file.path(dir, rel)
		if (!file.exists(path)) {
			.dw_reg_add(col, "generated", sprintf("%s is missing: dw_indicator_register(write = TRUE) writes it.", rel), file = rel)
			next
		}
		have <- readBin(path, "raw", n = max(1, file.size(path)))
		if (!identical(have, charToRaw(enc2utf8(tables[[rel]])))) {
			.dw_reg_add(col, "generated", sprintf("%s is out of date: it does not match the register and reference/.", rel), file = rel)
		}
	}
	if (!is.null(sch$layout$compare)) {
		found <- .dw_reg_find(dir, sch$layout$compare)
		# A sector never starts with _ : a table under such a folder was put away
		found <- found[!found$sector %in% sectors & !startsWith(found$sector, "_"), , drop = FALSE]
		for (i in seq_len(nrow(found))) if (.dw_reg_is_compare(file.path(dir, found$rel[i]))) {
			.dw_reg_add(col, "generated", sprintf("%s is a comparison table, but there is no sector master %s: delete the table, or put the master back.",
			                                      found$rel[i], .dw_reg_path(sch$layout, "master", found$sector[i])), file = found$rel[i])
		}
	}
	invisible(NULL)
}

#' Is the file a sector's comparison table, by its header line?
#' @keywords internal
#' @noRd
.dw_reg_is_compare <- function(path) {
	!dir.exists(path) &&
		identical(sub("\r$", "", readLines(path, n = 1L, warn = FALSE)), paste(.dw_reg_compare_cols, collapse = ","))
}

#' Write bytes to a file as they are
#' @keywords internal
#' @noRd
.dw_reg_write_bytes <- function(path, bytes) {
	con <- file(path, open = "wb")
	on.exit(close(con))
	writeBin(bytes, con)
	TRUE
}

#' Write the generated tables, each only when its bytes change
#' @return The tables written, as paths in the metadata folder.
#' @keywords internal
#' @noRd
.dw_reg_write_generated <- function(dir, tables, fn, base = "") {
	paths <- file.path(dir, names(tables))
	# A comparison table goes where the schema's template says: never over a file that is not one
	for (rel in setdiff(names(tables), paste0(base, "generated/", .dw_reg_table_names))) {
		path <- file.path(dir, rel)
		if (file.exists(path) && !.dw_reg_is_compare(path)) {
			stop(sprintf("[cso_toolkit.%s] %s exists and is not a comparison table, so nothing was written.\n  Why: `layout: compare:` in the schema puts a sector's comparison table there, and writing it would replace the file.\n  Fix: give the comparison tables another file name in the schema, or move the file. If it is a comparison table that was damaged (emptied, or left with merge-conflict marks), delete it.", fn, path), call. = FALSE)
		}
	}
	for (gdir in unique(dirname(paths))) {
		if (!dir.exists(gdir) && !dir.create(gdir, recursive = TRUE, showWarnings = FALSE)) {
			stop(sprintf("[cso_toolkit.%s] Could not create %s.\n  Why: the generated tables are written there.\n  Fix: check that the metadata folder can be written to.", fn, gdir), call. = FALSE)
		}
	}
	written <- character(0)
	for (rel in names(tables)) {
		path <- file.path(dir, rel)
		want <- charToRaw(enc2utf8(tables[[rel]]))
		if (file.exists(path) && identical(readBin(path, "raw", n = max(1, file.size(path))), want)) next
		ok <- tryCatch(.dw_reg_write_bytes(path, want), error = function(e) conditionMessage(e),
		               warning = function(w) conditionMessage(w))
		if (!isTRUE(ok)) {
			stop(sprintf("[cso_toolkit.%s] Could not write %s: %s\n  Why: the generated tables are written there.\n  Fix: check that the file is not open elsewhere and the folder can be written to.", fn, path, ok), call. = FALSE)
		}
		written <- c(written, rel)
	}
	written
}

# ============================================================================
# Findings
# ============================================================================

#' The findings as a data frame, with their severity, sorted
#' @keywords internal
#' @noRd
.dw_reg_findings <- function(col, enforcement, strict) {
	it <- if (col$n) col$items[seq_len(col$n)] else list()
	g <- function(k, v) vapply(it, function(x) x[[k]], v)
	kind <- g("kind", "")
	f <- .dw_reg_df(list(kind = kind,
	                     severity = if (isTRUE(strict)) rep("error", length(kind)) else unname(enforcement[kind]),
	                     sector = g("sector", NA_character_), indicator = g("indicator", NA_character_),
	                     field = g("field", NA_character_), file = g("file", NA_character_),
	                     line = g("line", NA_integer_), message = g("message", "")), length(it))
	if (nrow(f)) {
		f <- f[order(match(f$kind, .dw_reg_kinds), f$sector, f$indicator, f$file, f$line, f$field, f$message,
		             method = "radix"), , drop = FALSE]
		rownames(f) <- NULL
	}
	f
}

#' What each kind of finding is about, why it matters and what to do
#' @keywords internal
#' @noRd
.dw_reg_kind_text <- function(kind, base = "") {
	txt <- switch(kind,
		register_files = c("register files that are not as the schema expects",
			"a file that cannot be read, or a field in the wrong place, leaves its indicators or values out of the register.",
			"correct each file at the line given; the metadata folder's README says what goes in which file."),
		required_fields = c("required fields that are not set",
			"the schema marks these fields required: the run, or the hand-off to RDM, needs them.",
			"fill each one in, in the file the schema names for it, or give it a default in the sector master."),
		allowed_values = c("values the schema does not allow, or that do not read as their type",
			"a value that does not read as its type is left out of the register, and one outside the allowed values is not one the published copies know.",
			"use one of the values register/_schema.yml allows; write a value that is text in quotes."),
		codelist = c("codes on which the register and the codelist disagree",
			"a code DW writes must be in the codelist, or be pending with its request.",
			"request a code that is not in the codelist and mark it pending; make a pending code that is now in the codelist active."),
		plan_register = c("codes and files on which the run plan and the register disagree",
			"the plan says how the run is wired, and the register what each code is; for running, the plan wins.",
			"move the code in the plan or in the register, so that both say the same; give each active code a node of the plan that makes it, and each output file one node."),
		deposit = c("codes on which the deposit and the register disagree",
			"what is published should be what is registered.",
			"register the code, or stop publishing it."),
		after_export = c("codes on which the run's outputs and the register disagree",
			"the run made codes that the register does not have as active, or did not make one that it has.",
			"register the code, or correct the step that makes it."),
		downstream = c("fields that differ from their published copies",
			"the register is where these fields are kept; the published copies (the codelist, RDM) differ from it.",
			"bring the published copy up to date from generated/downstream_differences.csv, or correct the register; for a cut text, refresh reference/ with the full texts."),
		script_scan = c("codes the step scripts name that the register does not have",
			"a code a script writes should be registered.",
			"register the code, or list it in the master's `uses` when the sector only reads it."),
		generated = c("generated tables that are out of date",
			"the tables in generated/ are committed, and must be what the register and reference/ make.",
			"run dw_indicator_register(write = TRUE), then commit generated/."),
		c(kind, "", ""))
	# A register in _system/: its folders are named where they are
	if (nzchar(base)) txt <- gsub("(^| )(register/_schema\\.yml|generated/)", paste0("\\1", base, "\\2"), txt)
	txt
}

#' One kind's findings: what a message says of them
#' @return `list(what, why, fix)`: `what` is the first line and one line per
#'   finding, up to five.
#' @keywords internal
#' @noRd
.dw_reg_block <- function(kind, f, stops, schema_file, base = "") {
	txt <- .dw_reg_kind_text(kind, base)
	# A sector's comparison table can be anywhere in the metadata folder
	if (kind == "generated" && !all(startsWith(f$file, paste0(base, "generated/")))) {
		txt[2] <- "the generated tables are committed, and must be what the register and reference/ make."
		txt[3] <- "run dw_indicator_register(write = TRUE), delete a table that has no sector, then commit the tables."
	}
	n <- nrow(f)
	shown <- utils::head(f, 5L)
	# The file and line, unless the message starts with the file
	where <- ifelse(is.na(shown$file) | startsWith(shown$message, ifelse(is.na(shown$file), "", shown$file)), "",
	                ifelse(is.na(shown$line), paste0(shown$file, ": "), sprintf("%s line %d: ", shown$file, shown$line)))
	what <- c(sprintf("%d %s finding%s: %s.", n, kind, if (n == 1L) "" else "s", txt[1]),
	          paste0("  - ", where, shown$message),
	          if (n > 5L) sprintf("  - and %d more, in the result's `findings`.", n - 5L))
	level <- if (stops) sprintf("This kind stops: `enforcement:` in %s sets it to error, or strict = TRUE was passed.", schema_file)
	         else sprintf("This kind warns. To make it stop, set `%s: error` under `enforcement:` in %s, or pass strict = TRUE for one call.", kind, schema_file)
	list(what = paste(what, collapse = "\n"), why = txt[2], fix = paste0(txt[3], "\n  ", level))
}

# ============================================================================
# The seam for dw_run() (#462)
# ============================================================================

#' The run plan next to the register, for its sectors' domains
#'
#' For [dw_indicator_register()], so that `sector_has_domains` is the same
#' as in a run: the project profile's `dw_run_plan` when it is in `dir`,
#' else `<dir>/run_plan.yml`. Only `sectors:` and each sector's `domains:`
#' are read; a plan that cannot be read is left out (`dw_run()` stops on
#' it).
#'
#' @param dir The metadata folder.
#' @param fn,d The calling function's name and the debug flag.
#' @return `NULL`, or `list(file, domains)`: the plan's file name, and each
#'   sector's domains.
#' @keywords internal
#' @noRd
.dw_reg_find_plan <- function(dir, fn, d = FALSE) {
	one <- function(x) is.character(x) && length(x) == 1L && !is.na(x) && nzchar(x)
	key <- function(p) {
		p <- normalizePath(p, winslash = "/", mustWork = FALSE)
		if (.Platform$OS.type == "windows") tolower(p) else p
	}
	f <- NA_character_
	plan <- .try_get("dw_run_plan")
	pf <- .try_get("projectFolder")
	if (one(plan)) {
		if (!.dw_reg_is_abs(plan) && one(pf)) plan <- file.path(pf, plan)
		if (file.exists(plan) && identical(key(dirname(plan)), key(dir))) f <- plan
	}
	if (is.na(f) && file.exists(file.path(dir, "run_plan.yml"))) f <- file.path(dir, "run_plan.yml")
	if (is.na(f)) {
		.dw_dbg(fn, "run plan: none next to the register, so sector_has_domains is read from the register", d = d)
		return(NULL)
	}
	y <- .dw_reg_yaml(f)
	secs <- if (y$ok && .dw_reg_is_map(y$value)) y$value[["sectors"]] else NULL
	if (!.dw_reg_is_map(secs)) {
		.dw_dbg(fn, "run plan: ", f, " could not be read, so sector_has_domains is read from the register", d = d)
		return(NULL)
	}
	doms <- lapply(secs, function(x) if (.dw_reg_is_map(x) && .dw_reg_is_map(x[["domains"]])) names(x[["domains"]]) else character(0))
	.dw_dbg(fn, "run plan: ", f, "; sector_has_domains from its domains, for the sectors it lists", d = d)
	list(file = basename(f), domains = doms)
}

#' The metadata folder: `dir`, else the project profile's, else an error
#'
#' The folder that holds `register/`, `reference/` and `generated/`: `dir`
#' when it is given; else the folder of the project profile's `dw_run_plan`
#' (relative to `projectFolder` when it is a relative path), since the
#' register sits next to the plan (#462, plan section 3.5); else the
#' profile's metadata folder, `dwMetaData` (what `dw_root("meta")` gives),
#' for a profile that sets no `dw_run_plan` yet; else `projectFolder`,
#' where the plan is when the profile sets neither.
#'
#' @param dir `NULL`, or one folder path.
#' @param fn The calling function's name, for the envelope.
#' @return The folder, as a path.
#' @keywords internal
#' @noRd
.dw_register_dir <- function(dir = NULL, fn = "dw_indicator_register") {
	one <- function(x) is.character(x) && length(x) == 1L && !is.na(x) && nzchar(x)
	if (!is.null(dir)) {
		if (!one(dir)) {
			stop(sprintf("[cso_toolkit.%s] `dir` must be one folder path.\n  Why: the metadata folder holds register/, reference/ and generated/.\n  Fix: pass its path, or leave `dir` out to take it from the project profile.", fn), call. = FALSE)
		}
		return(dir)
	}
	pf <- .try_get("projectFolder")
	plan <- .try_get("dw_run_plan")
	if (one(plan)) {
		if (!.dw_reg_is_abs(plan) && one(pf)) plan <- file.path(pf, plan)
		return(dirname(plan))
	}
	meta <- .try_get("dwMetaData")
	if (one(meta)) return(meta)
	if (one(pf)) return(pf)
	stop(sprintf(paste0(
		"[cso_toolkit.%s] No metadata folder: `dir` was not given, and no project profile sets `dw_run_plan`, `dwMetaData` or `projectFolder`.\n",
		"  Why: the register is found next to the run plan, in the folder that holds register/, reference/ and generated/.\n",
		"  Fix: source the project profile first, or pass `dir`, such as \"01_dw_prep/010_metadata\"."), fn), call. = FALSE)
}

#' Read, merge, type and validate the register; raise nothing, write nothing
#'
#' For [dw_indicator_register()] and, from #462's PR 2 on, `dw_run()`: a
#' run's `plan` action and its start call this, raise the findings with
#' [.dw_register_raise()] under their own name, and count them by kind with
#' [.dw_register_counts()].
#'
#' @param dir The metadata folder (see [.dw_register_dir()]).
#' @param strict `TRUE`: every finding is an error, for this call.
#' @param check_generated Compare the committed tables in `generated/` with
#'   what the register makes (`generated` findings). `FALSE` when they are
#'   about to be written.
#' @param fn The calling function's name, for the envelope of a broken
#'   schema.
#' @param d The resolved debug flag.
#' @param plan `NULL`, or the run plan: its `domains` decide
#'   `sector_has_domains` for the sectors it lists; with its `nodes`, as
#'   `dw_run()` gives it (see `.dw_reg_check_plan()`), the
#'   plan-against-register rules run too (`plan_register` findings).
#' @return A list: `dir`; `schema`; `register` (one row per registered code);
#'   `findings` (one row per finding: `kind`, `severity`, `sector`,
#'   `indicator`, `field`, `file`, `line`, `message`); `completeness`;
#'   `differences`; `uses` (`sector`, `indicator`: the codes each master
#'   lists in `uses`); `unregistered` (`sector`, `indicator`, `why`: codes
#'   in a master that are not registered, for now those in more than one
#'   master); `tables` (the four generated files, as text); `counts`
#'   (findings per kind) and `masters` (the sector masters, and whether
#'   each was read).
#' @keywords internal
#' @noRd
.dw_register_load <- function(dir, strict = FALSE, check_generated = TRUE, fn = "dw_indicator_register", d = FALSE,
                              plan = NULL) {
	if (is.na(.dw_reg_base(dir, fn))) {
		stop(sprintf(paste0(
			"[cso_toolkit.%s] There is no register/ folder in %s, nor in its _system/ folder.\n",
			"  Why: the register is register/_schema.yml, a master per sector and their deep dives, in the metadata folder.\n",
			"  Fix: pass the metadata folder as `dir`; to start a register, copy templates/metadata/ from the toolkit."), fn, dir), call. = FALSE)
	}
	sch <- .dw_reg_schema(dir, fn)
	.dw_dbg(fn, sprintf("schema: %d fields; references: %s", length(sch$paths),
	                    if (length(sch$references)) paste(sprintf("%s (%d rows)", names(sch$references),
	                    vapply(sch$references, function(r) nrow(r$table), 0L)), collapse = ", ") else "none"), d = d)
	col <- .dw_reg_collector()
	rd <- .dw_reg_read_masters(dir, sch, col)
	rd <- .dw_reg_read_deep_dives(dir, sch, rd, col)
	reg <- .dw_reg_build(sch, rd, col)
	.dw_reg_check_required(sch, reg, rd, col, plan)
	.dw_reg_check_codelist(sch, reg, rd, col)
	if (!is.null(plan$nodes)) .dw_reg_check_plan(reg, rd, col, plan)
	down <- .dw_reg_downstream(sch, reg, rd, col)
	diffs <- down$differences
	comp <- .dw_reg_completeness(sch, reg)
	tables <- list(
		"indicator_register.csv" = .dw_reg_csv(.dw_reg_register_table(sch, reg)),
		"metadata_completeness.csv" = .dw_reg_csv(comp),
		"downstream_differences.csv" = .dw_reg_csv(diffs),
		"register.schema.json" = .dw_reg_json_schema(sch))
	files <- c(stats::setNames(tables, paste0(sch$base, "generated/", names(tables))), .dw_reg_compare_tables(sch, rd, down$all))
	if (check_generated) .dw_reg_check_generated(dir, files, col, sch, names(rd$sectors))
	findings <- .dw_reg_findings(col, sch$enforcement, strict)
	masters <- data.frame(sector = names(rd$sectors),
	                      file = vapply(rd$sectors, function(s) s$file, "", USE.NAMES = FALSE),
	                      read = vapply(rd$sectors, function(s) isTRUE(s$ok), NA, USE.NAMES = FALSE),
	                      stringsAsFactors = FALSE)
	.dw_dbg(fn, sprintf("masters: %s; deep dives read: %d", paste(sprintf("%s%s", masters$sector, ifelse(masters$read, "", " (not read)")), collapse = ", "),
	                    sum(!is.na(reg$deep_dive))), d = d)
	list(dir = dir, schema = sch, register = reg, findings = findings, completeness = comp, differences = diffs,
	     uses = rd$uses, unregistered = rd$unregistered, tables = tables, files = files, counts = .dw_register_counts(findings),
	     masters = masters)
}

#' The register's codes and their status, by sector and domain
#'
#' For `dw_run()` (#462, PR 2): its selection asks which codes a sector, or a
#' domain of one, has, to select codes that a node's shared steps make; the
#' plan-against-register rules compare each code's sector and domain with
#' the plan's. Codes counted as unregistered (in two masters, or in a master
#' that did not parse) are not here.
#'
#' @param x The result of [.dw_register_load()] or of
#'   [dw_indicator_register()].
#' @param sector,domain `NULL` for every one, or the sectors (domains) to
#'   keep.
#' @return A data frame with `sector`, `domain` (`NA` when not set, or when
#'   the schema has no `domain`), `indicator` and `status`, sorted.
#' @keywords internal
#' @noRd
.dw_register_codes <- function(x, sector = NULL, domain = NULL) {
	reg <- x$register
	out <- data.frame(sector = reg$sector,
	                  domain = if ("domain" %in% names(reg)) as.character(reg$domain) else rep(NA_character_, nrow(reg)),
	                  indicator = reg$indicator, status = as.character(reg$status), stringsAsFactors = FALSE)
	if (!is.null(sector)) out <- out[out$sector %in% sector, , drop = FALSE]
	if (!is.null(domain)) out <- out[!is.na(out$domain) & out$domain %in% domain, , drop = FALSE]
	out <- out[order(out$sector, out$domain, out$indicator, method = "radix"), , drop = FALSE]
	rownames(out) <- NULL
	out
}

#' The number of findings of each kind, every kind listed
#' @keywords internal
#' @noRd
.dw_register_counts <- function(findings) {
	stats::setNames(vapply(.dw_reg_kinds, function(k) sum(findings$kind == k), 0L), .dw_reg_kinds)
}

#' Raise the findings: a warning per kind that warns, then one error
#'
#' Each kind's warning lists up to five findings, with their file and line,
#' and says why the kind matters, what to do, and how to make it stop. The
#' kinds whose severity is error stop the call with one error, of class
#' `dw_register_error`, that carries them in `findings`.
#'
#' @param findings The findings, from [.dw_register_load()].
#' @param fn The calling function's name, for the envelope.
#' @param schema_file The schema, as the messages name it.
#' @param stopped Said after "kinds that stop" in the error: `dw_run()`
#'   adds that nothing was run.
#' @param base Where the register is (see [.dw_reg_base()]).
#' @return `findings`, invisibly, when nothing stops.
#' @keywords internal
#' @noRd
.dw_register_raise <- function(findings, fn = "dw_indicator_register", schema_file = "register/_schema.yml",
                               stopped = "", base = "") {
	if (!nrow(findings)) return(invisible(findings))
	kinds <- .dw_reg_kinds[.dw_reg_kinds %in% findings$kind]
	for (k in kinds) {
		f <- findings[findings$kind == k & findings$severity == "warn", , drop = FALSE]
		if (!nrow(f)) next
		b <- .dw_reg_block(k, f, FALSE, schema_file, base)
		.dw_warn("REGISTER_FINDINGS", fn, b$what, why = b$why, fix = b$fix)
	}
	err <- findings[findings$severity == "error", , drop = FALSE]
	if (nrow(err)) {
		ks <- kinds[kinds %in% err$kind]
		n <- vapply(ks, function(k) sum(err$kind == k), 0L)
		block <- function(k) {
			b <- .dw_reg_block(k, err[err$kind == k, , drop = FALSE], TRUE, schema_file, base)
			paste0(b$what, "\n  Why: ", b$why, "\n  Fix: ", b$fix)
		}
		msg <- paste0("[cso_toolkit.", fn, "] The register has findings of kinds that stop", stopped, ": ",
		              paste(sprintf("%s (%d)", ks, n), collapse = ", "), ".\n",
		              paste(vapply(ks, block, ""), collapse = "\n"))
		stop(structure(class = c("dw_register_error", "error", "condition"),
		               list(message = msg, call = NULL, findings = err)))
	}
	invisible(findings)
}

# ============================================================================
# dw_indicator_register
# ============================================================================

#' Read and check the indicator register; rebuild its generated tables
#'
#' The indicator register is the one home for each indicator's metadata in a
#' consumer repository's metadata folder (in DW-Production,
#' `01_dw_prep/010_metadata/`). Each sector has a **master**,
#' `register/<sector>.yml`, that lists its indicators and says how DW makes
#' each one; each indicator may have a **deep dive**,
#' `register/<sector>/<CODE>.yml`, with how it is described and how it
#' reports on results. `register/_schema.yml` says what each field means,
#' which of the two files it lives in, its type, whether it is required, its
#' allowed values and where it is published. The sector's owners, its
#' database manager and its unit chief, keep the master and the deep dives;
#' the DW team keeps the schema.
#'
#' Those are the places by default. The schema's `layout:` can put the
#' masters and the deep dives elsewhere in the metadata folder, with
#' `{sector}` and `{code}` standing for the sector and the code: a
#' repository whose code sits in a folder per sector can mirror it, with
#' `master: "{sector}/register.yml"` and
#' `deep_dive: "{sector}/indicators/{code}.yml"`. The templates
#' do not move the schema, `reference/` or `generated/`. A sector whose name
#' starts with `_` is not read as one. The names a template fixes, such as
#' `register.yml`, are matched as they are spelled on every file system, so
#' that the register is the same on Windows, macOS and Linux.
#'
#' The function reads every master and deep dive, merges each master's
#' `defaults` into its indicators, reads every value with the type the
#' schema gives it, and checks the register. It returns the merged register,
#' one row per indicator, and what it found. Only `write = TRUE` writes, and
#' only the four tables in `generated/`, and the sectors' comparison tables
#' when the layout asks for them.
#'
#' **A `_system/` folder.** `register/` and `generated/` can sit together in
#' `_system/` in the metadata folder, so that what the toolkit reads and writes
#' is in one place and the folders beside it are the sectors'. There is nothing
#' to set: the schema is looked for at `register/_schema.yml`, then at
#' `_system/register/_schema.yml`, and one in each place stops the call.
#' Every path in the schema (`layout:`, `references:`) stays relative to the
#' metadata folder, so `reference/` can be anywhere in it, and the default
#' layout is then `_system/register/<sector>.yml` and
#' `_system/register/<sector>/<CODE>.yml`.
#'
#' **What stops, and what warns.** A broken schema stops the call: a
#' reference or a column it names does not exist, or it has a key it does
#' not know. Everything about the register files themselves is a finding,
#' and every finding is a warning unless the schema's `enforcement:` sets its
#' kind to `error`, or `strict = TRUE` makes every kind an error for this
#' call. Most fields may stay blank: a missing `required` field is a
#' warning, and a missing `expected` field is only counted.
#'
#' @section Reading the files:
#' * **Defaults.** A master's `defaults` apply to each of its indicators,
#'   field by field and into nested fields (`production.unit.measure`). An
#'   indicator's own value wins; a `~` (not set) never erases a default.
#' * **Each field in one file.** The schema's `file:` says whether a field
#'   lives in the master or the deep dive, and `scope: sector` marks a field
#'   set once for the sector at the top of the master, such as
#'   `owners.database_manager`. A field found in the other file, or not in
#'   the schema, is a `register_files` finding and is not read.
#' * **Types.** Every value is read as the text written, then takes the
#'   schema's `type`: `string` (the default), `logical`, `integer`, `date`
#'   (`YYYY-MM-DD`, kept as text) or `string_or_by_sex` (one text, or a map
#'   `{_T: , F: , M: }`). So `2.2`, `1.10`, `012` and `Yes` stay as written
#'   in a text field, where R's `yaml` package alone would read the numbers
#'   2.2, 1.1 and 10 and the boolean `TRUE`; an integer field reads `012` as
#'   12. Surrounding white space is dropped, and an empty text counts as not
#'   set.
#' * **Codes.** A deep dive's code is its file name, and must be in its
#'   sector's master. A code is registered in one master only: one in two is
#'   registered in neither until one entry goes.
#' * **References.** `references:` names frozen tables keyed by code, in
#'   `reference/` (a `.csv` file, or a `.yml` file of records keyed by code,
#'   such as unicefdata's RDM files). The references named `codelist` and
#'   `pending` are the codelist and the list of requested codes; a field's
#'   `compare: <reference>.<column>` names the published copy it is compared
#'   with.
#'
#' @section Findings:
#' Each finding has a kind. The kinds made here:
#' * `register_files`: a file that does not parse (skipped, with its file and
#'   line, so its codes are not registered); a field in the wrong file or
#'   not in the schema; a deep dive whose code is not in its master; a code
#'   in two masters; a code that cannot name a file on Windows, or two that
#'   differ only by case.
#' * `required_fields`: a `required` field (or a `required_if` field whose
#'   condition holds: `sector_has_domains`, when the run plan gives the
#'   sector domains, or, for a sector the plan does not list or with no
#'   plan, when one of the sector's indicators has a `domain`) that is not
#'   set after the defaults. The run plan is the project profile's
#'   `dw_run_plan` when it is in `dir`, else `run_plan.yml` in `dir`; only
#'   its sectors and their domains are read here.
#' * `allowed_values`: a value outside the field's `values` or `values_from`,
#'   or one that does not read as its type.
#' * `codelist`: an `active` code not in the codelist; a `pending` code with
#'   no `name`; a `pending` code now in the codelist, which can become
#'   `active`; a code in the pending list that is not `pending` in the
#'   register.
#' * `downstream`: a field that differs from its `compare` reference,
#'   ignoring differences of white space only (a `pending` code is not
#'   compared with a reference that does not have it yet); a reference value
#'   that ends in `"..."`, a cut text (no difference when the register's text
#'   starts with what is left of it).
#' * `generated`: with `write = FALSE`, a table in `generated/` that is
#'   missing or is not what the register makes.
#'
#' `plan_register` is made by [dw_run()], which reads the register with its
#' run plan: a code the plan lists under another sector or domain than the
#' register, an `active` code that no node of the plan makes, a `domain`
#' that is not in the plan, and one output file listed by two nodes. The
#' schema also names `deposit`, `after_export` and `script_scan`, which
#' `dw_run()`'s `check` action and the end of an export will make (#462).
#'
#' @section Generated tables:
#' With `write = TRUE`, in `generated/`, each written only when its bytes
#' change, UTF-8 with LF line ends, sorted by code, and made from the
#' register and `reference/` alone, so that the same files always give the
#' same bytes:
#' * `indicator_register.csv`: one row per indicator: `INDICATOR`, `SECTOR`,
#'   every field that has a `csv:` column (a label by sex adds `<column>_F`
#'   and `<column>_M`), `SOURCE_FILE` (its master) and `DEEP_DIVE` (its deep
#'   dive, or empty);
#' * `metadata_completeness.csv`: for each sector and field, `SECTION`,
#'   `FILE`, `NEED` (required, required_if, expected or optional), the
#'   number of `INDICATORS`, the number `FILLED` and their `SHARE`;
#' * `downstream_differences.csv`: one row per difference, with
#'   `INDICATOR`, `SECTOR`, `FIELD`, `TARGET` (the reference),
#'   `REGISTER_VALUE`, `TARGET_VALUE` and `DIFFERENCE` (`differs`,
#'   `register only` or `target only`): each sector's owners bring the
#'   published copies up to date from their rows;
#' * a comparison table for each sector, only when the schema's `layout:` has a
#'   `compare:` path, such as `"{sector}/compare_with_sources.csv"`: one row
#'   per indicator and column a field is compared with, whatever the result,
#'   with `INDICATOR`, `FIELD`, `TARGET` (`<reference>.<column>`), `REGISTER_VALUE`, `TARGET_VALUE` and `RESULT`: `same`,
#'   `differs`, `register only`, `target only`, `not set` (in neither), `cut
#'   short` (the reference's text is cut, and the register's starts with what
#'   is left) or `not published` (a `pending` code the reference does not have
#'   yet). A sector's owners see there, side by side, what they wrote and what
#'   is published. It is written and checked like the tables in `generated/`,
#'   and never over a file that is not a comparison table; the table of a
#'   sector that no longer has a master is a `generated` finding;
#' * `register.schema.json`: a JSON Schema made from `_schema.yml`, for
#'   editors. A first line
#'   `# yaml-language-server: $schema=../generated/register.schema.json` in a
#'   master (`../../` in a deep dive: as many `../` as the file is deep)
#'   gives field hints, lists of allowed values and errors as you type in
#'   VS Code.
#'
#' @section Errors:
#' Stops with a `[cso_toolkit.dw_indicator_register]` envelope when the
#' schema is broken (every problem listed), when there is no `register/`
#' folder or no metadata folder, when an argument is not one `TRUE` or
#' `FALSE`, or when a finding's kind is set to stop. That last error has
#' class `dw_register_error` and carries the findings that stopped it:
#' `tryCatch(dw_indicator_register(strict = TRUE), dw_register_error =
#' function(e) e$findings)`. Nothing is written when the call stops.
#'
#' @section Warnings:
#' One `[cso_toolkit.dw_indicator_register]` warning for each kind with
#' findings that warn: their number, the first five with their file and
#' line, why the kind matters and what to do.
#'
#' @param dir Character or `NULL`. The metadata folder, which holds
#'   `register/`, `reference/` and `generated/` (the first and the last may
#'   be in its `_system/` folder). `NULL` (default): the
#'   folder of the project profile's `dw_run_plan` (the register sits next to
#'   the run plan; a relative `dw_run_plan` is taken from `projectFolder`),
#'   else the profile's metadata folder, `dwMetaData`, else
#'   `projectFolder`.
#' @param write Logical. `TRUE` writes the four tables in `generated/`, and
#'   the sectors' comparison tables when the layout asks for them;
#'   `FALSE` (default) writes nothing, and reports the committed tables that
#'   are out of date.
#' @param strict Logical. `TRUE` makes every finding an error, for this call
#'   only: the call stops if there is any. Default `FALSE`: each kind warns
#'   or stops as the schema's `enforcement:` says.
#' @param verbose Logical or `NULL`. Show a summary: the sectors and
#'   indicators read, the findings by kind and the tables written. `NULL`
#'   (default) inherits `getOption("dw.verbose", TRUE)`; set `TRUE`/`FALSE`
#'   to override for this call. See [dw_verbosity()]. Warnings and errors are
#'   raised either way.
#' @param debug Logical or `NULL`. Show internal troubleshooting detail (the
#'   folder used, the schema's fields and references, the masters read).
#'   `NULL` (default) inherits `getOption("dw.debug", FALSE)`; implies
#'   `verbose`. See [dw_verbosity()].
#'
#' @return Invisibly, a list:
#' * `register`: a data frame, one row per registered indicator, sorted by
#'   code: `indicator`, `sector`, a column per field of the schema, named by
#'   its path (such as `production.unit.measure`) and typed by it (a label by
#'   sex is a list column: one text, or a named character vector), then
#'   `source_file` and `deep_dive` (`NA` when there is none);
#' * `findings`: a data frame, one row per finding: `kind`, `severity`
#'   (`"warn"` or `"error"`), `sector`, `indicator`, `field`, `file` (in the
#'   metadata folder), `line` and `message`;
#' * `completeness`, `differences`: the tables written to
#'   `metadata_completeness.csv` and `downstream_differences.csv`;
#' * `uses`: the codes each master reads as inputs (`sector`, `indicator`);
#' * `counts`: the number of findings of each kind, every kind named;
#' * `written`: the tables written by this call (none are written when they
#'   have not changed);
#' * `dir`: the metadata folder.
#'
#' @seealso [dw_indicator_register_seed()], to write a sector's deep dives
#'   from a reference; [dw_log_output()] and [dw_log_compare()], the run's
#'   records; [dw_root()] for the profile's folders. The handbook chapter "The
#'   indicator register" and `templates/metadata/` in the toolkit, with a
#'   schema to start from and a README for the owners.
#' @examples
#' d <- tempfile("dw_register_")
#' dir.create(file.path(d, "register", "xx"), recursive = TRUE)
#' dir.create(file.path(d, "reference"))
#' writeLines(c(
#'   "references:",
#'   "  codelist: {file: reference/codelist.csv, key: INDICATOR}",
#'   "fields:",
#'   "  owners.database_manager: {file: master, scope: sector, required: true, csv: DATABASE_MANAGER}",
#'   "  name: {file: master, required: true, compare: codelist.INDICATOR_NAME, csv: NAME}",
#'   "  status: {file: master, required: true, values: [active, pending, retired], csv: STATUS}",
#'   "  production.output: {file: master, required: true, csv: OUTPUT}",
#'   "  rbm.sp_indicator: {file: deep_dive, expected: true, csv: SP_INDICATOR}"),
#'   file.path(d, "register", "_schema.yml"))
#' # A sector master: its owners, a default output, and two indicators
#' writeLines(c(
#'   "owners:",
#'   "  database_manager: \"<team handle>\"",
#'   "defaults:",
#'   "  production:",
#'   "    output: dw_xx.csv",
#'   "indicators:",
#'   "  XX_ONE:",
#'   "    name: \"Example indicator one\"",
#'   "    status: active",
#'   "  XX_TWO:",
#'   "    name: \"Example indicator two\"",
#'   "    status: pending"),
#'   file.path(d, "register", "xx.yml"))
#' # A deep dive: 2.2 stays the text "2.2"
#' writeLines(c("rbm:", "  sp_indicator: 2.2"), file.path(d, "register", "xx", "XX_ONE.yml"))
#' # The codelist names XX_ONE differently; XX_TWO is pending, not in it yet
#' writeLines(c("INDICATOR,INDICATOR_NAME", "XX_ONE,Example indicator 1"),
#'            file.path(d, "reference", "codelist.csv"))
#'
#' # Read and check. The name that differs (a downstream finding) and the
#' # tables not written yet in generated/ (generated findings) are warnings.
#' reg <- suppressWarnings(dw_indicator_register(d))
#' reg$register[, c("indicator", "status", "production.output", "rbm.sp_indicator")]
#' reg$findings[, c("kind", "indicator", "message")]
#'
#' # Rebuild generated/; the downstream finding still warns
#' reg <- suppressWarnings(dw_indicator_register(d, write = TRUE))
#' reg$written
#'
#' # strict = TRUE makes every finding an error, for one call
#' res <- tryCatch(dw_indicator_register(d, strict = TRUE),
#'                 dw_register_error = function(e) e$findings)
#' res$kind
#'
#' unlink(d, recursive = TRUE)
#' @export
dw_indicator_register <- function(dir = NULL, write = FALSE, strict = FALSE, verbose = NULL, debug = NULL) {
	fn <- "dw_indicator_register"
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	for (a in c("write", "strict")) {
		val <- get(a)
		if (!is.logical(val) || length(val) != 1L || is.na(val)) {
			stop(sprintf("[cso_toolkit.%s] `%s` must be TRUE or FALSE.\n  Fix: pass %s = TRUE or %s = FALSE.", fn, a, a, a), call. = FALSE)
		}
	}
	dir <- .dw_register_dir(dir, fn)
	.dw_dbg(fn, "metadata folder: ", dir, " | write=", write, " | strict=", strict, d = d)
	x <- .dw_register_load(dir, strict = strict, check_generated = !write, fn = fn, d = d,
	                       plan = .dw_reg_find_plan(dir, fn, d))
	if (v) {
		reg <- x$register
		counts <- x$counts[x$counts > 0L]
		.dw_msg(fn, sprintf("%s: %d sector master(s), %d indicator(s), %d with a deep dive.",
		                    if (identical(x$schema$layout[.dw_reg_layout_keys], .dw_reg_layout_at(x$schema$base))) file.path(dir, paste0(x$schema$base, "register")) else dir,
		                    nrow(x$masters), nrow(reg), sum(!is.na(reg$deep_dive))),
		        "\n  findings: ", if (length(counts)) paste(sprintf("%s %d", names(counts), counts), collapse = ", ") else "none", v = v)
	}
	.dw_register_raise(x$findings, fn = fn, schema_file = x$schema$file, base = x$schema$base)
	written <- character(0)
	if (write) {
		written <- .dw_reg_write_generated(dir, x$files, fn, x$schema$base)
		.dw_msg(fn, if (length(written)) paste0("wrote ", paste(written, collapse = ", ")) else paste0(x$schema$base, "generated/ is up to date: nothing to write"),
		        if (length(written) && length(written) < length(x$files)) sprintf("; %d unchanged", length(x$files) - length(written)) else "", v = v)
	}
	invisible(list(register = x$register, findings = x$findings, completeness = x$completeness,
	               differences = x$differences, uses = x$uses, counts = x$counts, written = written, dir = dir))
}

# ============================================================================
# Seeding the deep dives from a reference (#500)
# ============================================================================

#' The deep-dive fields a reference seeds: those whose `compare:` names it
#'
#' @return The fields, in the schema's order, each with `columns`: the
#'   reference's columns it is compared with (usually one).
#' @keywords internal
#' @noRd
.dw_reg_seed_fields <- function(sch, reference) {
	out <- list()
	for (f in sch$fields) {
		if (f$file != "deep_dive") next
		rcs <- lapply(f$compare, .dw_reg_ref_col)
		cols <- unique(vapply(Filter(function(rc) !is.null(rc) && rc[1] == reference, rcs), function(rc) rc[2], ""))
		if (!length(cols)) next
		f$columns <- cols
		out[[f$path]] <- f
	}
	out
}

#' A text as a YAML double-quoted scalar that reads back as the same text
#'
#' JSON's escapes, which YAML reads the same, and `\uXXXX` for the
#' characters YAML does not allow in a file (DEL, the C1 controls, U+FFFE
#' and U+FFFF) or reads as a line break and folds (U+0085, U+2028, U+2029).
#' @keywords internal
#' @noRd
.dw_reg_yaml_str <- function(s) {
	s <- .dw_reg_json_str(s)
	cps <- utf8ToInt(s)
	odd <- unique(cps[(cps >= 0x7FL & cps <= 0x9FL) | cps %in% c(0x2028L, 0x2029L, 0xFFFEL, 0xFFFFL)])
	for (cp in odd) s <- gsub(intToUtf8(cp), sprintf("\\u%04x", cp), s, fixed = TRUE)
	s
}

#' A field path's name as a YAML key that reads back as the same name
#'
#' A path's names are letters, digits and _, but YAML reads a few of them
#' as something else when they are not quoted: `null` as no key at all,
#' `true`, `yes`, `on` and the like as booleans.
#' @keywords internal
#' @noRd
.dw_reg_yaml_key <- function(k) {
	if (tolower(k) %in% c("null", "true", "false", "yes", "no", "on", "off", "y", "n")) paste0("\"", k, "\"") else k
}

#' A reference's value as a YAML scalar of its field's type
#'
#' @param s The reference's text, trimmed and set.
#' @param f The field.
#' @return `list(yaml)`: the scalar as the deep dive writes it (a text in
#'   double quotes, escaped by `.dw_reg_yaml_str()`; a boolean as true or
#'   false; a whole number in digits; a date as quoted text); or
#'   `list(problem)`: words for the error.
#' @keywords internal
#' @noRd
.dw_reg_seed_scalar <- function(s, f) {
	switch(f$type,
		logical = {
			l <- .dw_reg_logical(s, numeric = TRUE)
			if (is.na(l)) list(problem = "does not read as true or false") else list(yaml = if (l) "true" else "false")
		},
		integer = {
			i <- if (grepl("^[+-]?[0-9]+$", s)) suppressWarnings(as.integer(s)) else NA_integer_
			if (!is.na(i)) list(yaml = as.character(i))
			else list(problem = if (grepl("^[+-]?[0-9]+$", s)) "is a whole number too large for an integer field" else "is not a whole number")
		},
		date = {
			ok <- grepl("^[0-9]{4}-[0-9]{2}-[0-9]{2}$", s) && !is.na(as.Date(s, format = "%Y-%m-%d", optional = TRUE))
			if (ok) list(yaml = .dw_reg_yaml_str(s)) else list(problem = "is not a date written YYYY-MM-DD")
		},
		list(yaml = .dw_reg_yaml_str(s)))
}

#' A deep dive's lines: its fields nested by path
#'
#' Grouped by their first name (such as `metadata`), then by the next: each
#' group, and each field in it, in the order the schema first gives it.
#'
#' @param items A list, in the schema's order, each with `seg` (the field's
#'   path, split at its dots) and either `yaml` (its value) or `note` (why it
#'   is not set, written as a comment where the value would be).
#' @keywords internal
#' @noRd
.dw_reg_seed_body <- function(items, depth = 0L) {
	pad <- strrep("  ", depth)
	out <- character(0)
	for (h in unique(vapply(items, function(it) it$seg[1], ""))) {
		mine <- Filter(function(it) it$seg[1] == h, items)
		if (length(mine[[1]]$seg) == 1L) {
			# A path is a field or holds fields, never both: one item here.
			it <- mine[[1]]
			out <- c(out, if (!is.null(it$yaml)) paste0(pad, .dw_reg_yaml_key(h), ": ", it$yaml)
			              else paste0(pad, "# ", strwrap(paste0(h, ": ", it$note), width = 76L - nchar(pad))))
		} else {
			out <- c(out, paste0(pad, .dw_reg_yaml_key(h), ":"),
			         .dw_reg_seed_body(lapply(mine, function(it) { it$seg <- it$seg[-1L]; it }), depth + 1L))
		}
	}
	out
}

#' A seeded deep dive's header: what it is, where its values come from, and
#' who keeps it
#' @keywords internal
#' @noRd
.dw_reg_seed_header <- function(code, name, ref, day, rel = "register/<sector>/<CODE>.yml", base = "") {
	# generated/ is in the metadata folder, or in _system/ in it: as many ../ as
	# the deep dive is deep below the folder that holds both
	shared <- nzchar(base) && startsWith(rel, base)
	below <- if (shared) substring(rel, nchar(base) + 1L) else rel
	up <- paste0(strrep("../", lengths(regmatches(below, gregexpr("/", below, fixed = TRUE)))), if (!shared) base)
	txt <- c(
		sprintf("The deep dive of %s%s: how it is described, and how it reports on results.",
		        code, if (is.na(name)) "" else sprintf(" (%s)", name)),
		sprintf(paste0("Seeded on %s by dw_indicator_register_seed() from the reference %s (%s), its record for %s: ",
		               "each value below is the reference's, copied as it is."), day, ref$name, ref$file, code),
		paste0("The sector's owners keep this file from here on: a value changed here and not yet in the reference ",
		       "shows in ", base, "generated/downstream_differences.csv, from which the published copy is brought up to date."))
	c(sprintf("# yaml-language-server: $schema=%sgenerated/register.schema.json", up),
	  paste0("# ", unlist(lapply(txt, strwrap, width = 76L))))
}

#' Seed a sector's deep dives from a reference
#'
#' Writes a deep dive, `register/<sector>/<CODE>.yml` (or where the schema's
#' `layout:` puts it), for each code of a
#' sector's master that a reference (by default RDM, `reference/` holding a
#' frozen copy) has, with the values the register compares with that
#' reference. After the seed, the register's `downstream` check finds no
#' difference on the fields copied: the published copy and the register
#' start the same, and the sector's owners keep the deep dives from then on.
#'
#' **Which values.** The fields are the deep-dive fields whose `compare:` in
#' `register/_schema.yml` names the reference (`compare: rdm.definition`
#' seeds `metadata.definition` from the reference's `definition` column); a
#' master's field is never written. They are grouped by their first name
#' (such as `metadata`), each group and each field in the order the schema
#' gives them. For each code, a value is copied when the reference sets it:
#' * a text as it is, in double quotes with JSON's escapes, so that `2.2`,
#'   `1.10` and `Yes` stay the texts written; a line break, a quote, a
#'   control character and the few characters YAML folds or does not allow
#'   in a file are written as escapes, so the register reads back the same
#'   text. A list in a YAML reference is its items joined with `"; "`, as
#'   the register compares it;
#' * a `logical` field as `true` or `false` (the reference may write `1` and
#'   `0`), an `integer` field in digits, a `date` field as `"YYYY-MM-DD"`;
#' * a text that ends in `"..."` or an ellipsis is cut short: it is not
#'   copied, and a comment where it would be says so, for the owners to set
#'   it from the full text.
#'
#' A value outside a field's `values:` is copied as it is; the register's
#' `allowed_values` check then shows it. A field compared with two columns
#' of the reference is copied only when both hold the same value, since the
#' register compares it with each.
#'
#' **Which files.** A deep dive that exists is kept as it is unless
#' `overwrite = TRUE`, which replaces the whole file (values the owners
#' added by hand go too; git keeps the old file). A code the reference does
#' not have, or for which it has nothing to copy, gets no file, and a deep
#' dive it has already is left as it is. So does a code the register cannot
#' give a file: one in two masters, one that is not a valid code, or one
#' that differs from another only by case; and a code whose deep-dive path
#' is a folder. Each file
#' starts with a header: the day, the reference and its record, and that the
#' sector's owners keep the file from then on. Files are UTF-8 with LF line
#' ends; the same register, reference and `date` give the same bytes.
#'
#' A register in the metadata folder's `_system/` is found there, as
#' [dw_indicator_register()] finds it: the paths above are then in `_system/`.
#'
#' Run [dw_indicator_register()] with `write = TRUE` next: it checks the
#' register with the new deep dives and rebuilds `generated/`.
#'
#' @section Errors:
#' Stops with a `[cso_toolkit.dw_indicator_register_seed]` envelope, and
#' writes nothing, when an argument is wrong; when there is no `register/`
#' folder, the schema is broken (as [dw_indicator_register()] reports it), it
#' has no reference of that name, or no deep-dive field is compared with it;
#' when the sector has no master or its master does not parse; and when a
#' value to copy does not read as its field's type (every such value is
#' listed): a reference column that does not hold what the schema says
#' should be put right before anything is copied from it.
#'
#' @param sector Character. The sector, as it is named in its master's path
#'   (`"xx"` for `register/xx.yml`).
#' @param dir Character or `NULL`. The metadata folder, which holds
#'   `register/` and `reference/`. `NULL` (default): found as
#'   [dw_indicator_register()] finds it, from the project profile.
#' @param reference Character. The reference to seed from, a name in the
#'   schema's `references:`. Default `"rdm"`.
#' @param overwrite Logical. `TRUE` replaces a deep dive that exists (a file
#'   with the same bytes is left alone). Default `FALSE`: it is kept.
#' @param date A `Date`, or text written `YYYY-MM-DD`: the day each header
#'   records. Default: today.
#' @param verbose Logical or `NULL`. Show a summary: the deep dives written,
#'   kept and skipped, and the values not copied by reason. `NULL` (default)
#'   inherits `getOption("dw.verbose", TRUE)`; set `TRUE`/`FALSE` to override
#'   for this call. See [dw_verbosity()]. Errors are raised either way.
#' @param debug Logical or `NULL`. Show internal troubleshooting detail (the
#'   folder used, the reference and the fields seeded). `NULL` (default)
#'   inherits `getOption("dw.debug", FALSE)`; implies `verbose`. See
#'   [dw_verbosity()].
#'
#' @return Invisibly, a list:
#' * `files`: a data frame, one row per code of the sector's master, in its
#'   order: `indicator`, `file` (its deep dive, in the metadata folder),
#'   `status` (`"written"`, `"overwritten"`, `"unchanged"`, `"kept"` or
#'   `"skipped"`), `values` (the values copied into it) and `why` (for a
#'   file kept or skipped; `NA` otherwise);
#' * `values`: a data frame, one row per field for each code the reference
#'   has (a code skipped for its name or its path has none): `indicator`,
#'   `field`, `reference` (`<reference>.<column>`), `value` (the reference's
#'   text), `copied` and `why` (why it was not copied: not set in the
#'   reference, the deep dive exists, the reference's two columns differ, or
#'   cut short; `NA` when copied);
#' * `written`: the files written by this call, in the metadata folder;
#' * `dir`: the metadata folder.
#'
#' @seealso [dw_indicator_register()], which checks the register and
#'   compares it with the references. The handbook chapter "The indicator
#'   register".
#' @examples
#' d <- tempfile("dw_register_seed_")
#' dir.create(file.path(d, "register"), recursive = TRUE)
#' dir.create(file.path(d, "reference"))
#' writeLines(c(
#'   "references:",
#'   "  rdm: {file: reference/rdm.yml, key: code}",
#'   "fields:",
#'   "  name: {file: master, required: true}",
#'   "  status: {file: master, required: true, values: [active, pending, retired]}",
#'   "  metadata.definition: {file: deep_dive, compare: rdm.definition}",
#'   "  rbm.sp_indicator: {file: deep_dive, compare: rdm.sp_indicator}",
#'   "  flags.is_sdg: {file: deep_dive, type: logical, compare: rdm.is_sdg}"),
#'   file.path(d, "register", "_schema.yml"))
#' writeLines(c(
#'   "indicators:",
#'   "  XX_ONE: {name: \"Example indicator one\", status: active}",
#'   "  XX_TWO: {name: \"Example indicator two\", status: pending}"),
#'   file.path(d, "register", "xx.yml"))
#' # A frozen copy of the reference: XX_TWO is not in it yet
#' writeLines(c(
#'   "indicators:",
#'   "  XX_ONE:",
#'   "    definition: Share of the example population with the example characteristic.",
#'   "    sp_indicator: '1.10'",
#'   "    is_sdg: true"),
#'   file.path(d, "reference", "rdm.yml"))
#'
#' s <- dw_indicator_register_seed("xx", d, date = "2026-12-21")
#' s$files
#' cat(readLines(file.path(d, "register", "xx", "XX_ONE.yml")), sep = "\n")
#'
#' # The register and the reference now agree on every field copied
#' reg <- suppressWarnings(dw_indicator_register(d, verbose = FALSE))
#' reg$differences
#'
#' # A second seed keeps the deep dive the owners now keep
#' dw_indicator_register_seed("xx", d)$files[, c("indicator", "status")]
#'
#' unlink(d, recursive = TRUE)
#' @export
dw_indicator_register_seed <- function(sector, dir = NULL, reference = "rdm", overwrite = FALSE, date = Sys.Date(),
                                       verbose = NULL, debug = NULL) {
	fn <- "dw_indicator_register_seed"
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	stop_env <- function(...) stop(paste0("[cso_toolkit.", fn, "] ", ...), call. = FALSE)
	one <- function(x) is.character(x) && length(x) == 1L && !is.na(x) && nzchar(trimws(x))
	if (missing(sector) || !one(sector)) {
		stop_env("`sector` must be one sector, such as \"xx\".\n",
		         "  Why: the deep dives are seeded one sector at a time, for the codes of its master (register/<sector>.yml, unless the schema's `layout:` puts it elsewhere).\n",
		         "  Fix: pass the sector as it is named in its master's path.")
	}
	if (!one(reference)) {
		stop_env("`reference` must be one reference's name, such as \"rdm\".\n",
		         "  Fix: pass a name that register/_schema.yml gives under `references:`.")
	}
	if (!is.logical(overwrite) || length(overwrite) != 1L || is.na(overwrite)) {
		stop_env("`overwrite` must be TRUE or FALSE.\n  Fix: pass overwrite = TRUE or overwrite = FALSE.")
	}
	day <- NA_character_
	if (inherits(date, "Date") && length(date) == 1L && !is.na(date)) {
		day <- format(date, "%Y-%m-%d")
	} else if (one(date)) {
		s <- trimws(date)
		if (grepl("^[0-9]{4}-[0-9]{2}-[0-9]{2}$", s) && !is.na(as.Date(s, format = "%Y-%m-%d", optional = TRUE))) day <- s
	}
	if (is.na(day)) {
		stop_env("`date` must be one day: a Date, or text written YYYY-MM-DD.\n",
		         "  Why: it is the day the header of each deep dive records.\n",
		         "  Fix: leave it out for today, or pass one such as \"2026-12-21\".")
	}
	sector <- trimws(sector)
	reference <- trimws(reference)
	dir <- .dw_register_dir(dir, fn)
	if (is.na(.dw_reg_base(dir, fn))) {
		stop_env(sprintf("There is no register/ folder in %s, nor in its _system/ folder.\n", dir),
		         "  Why: the deep dives are seeded into the register: register/_schema.yml, a master per sector and their deep dives.\n",
		         "  Fix: pass the metadata folder as `dir`; to start a register, copy templates/metadata/ from the toolkit.")
	}
	sch <- .dw_reg_schema(dir, fn)
	ref <- sch$references[[reference]]
	if (is.null(ref)) {
		stop_env(sprintf("%s has no reference `%s`; its references are %s.\n", sch$file, reference,
		                 if (length(sch$references)) paste(names(sch$references), collapse = ", ") else "none"),
		         "  Why: the deep dives are seeded from a frozen reference that the schema names under `references:`.\n",
		         "  Fix: pass one of those names as `reference`, or add the reference to the schema.")
	}
	fields <- .dw_reg_seed_fields(sch, reference)
	if (!length(fields)) {
		stop_env(sprintf("No deep-dive field is compared with the reference `%s`: none has `compare: %s.<column>` in %s, so there is nothing to seed.\n",
		                 reference, reference, sch$file),
		         "  Why: the seed copies only the fields the register compares with the reference, so that what it writes is what the downstream check reads.\n",
		         "  Fix: pass another reference, or give the deep-dive fields their `compare:` in the schema.")
	}
	.dw_dbg(fn, sprintf("metadata folder: %s | reference %s: %s, %d record(s) | fields: %s | overwrite=%s | date=%s",
	                    dir, reference, ref$file, nrow(ref$table), paste(names(fields), collapse = ", "), overwrite, day), d = d)
	col <- .dw_reg_collector()
	rd <- .dw_reg_read_masters(dir, sch, col)
	info <- rd$sectors[[sector]]
	if (is.null(info)) {
		stop_env(sprintf("There is no sector master %s; the masters are %s.\n", .dw_reg_path(sch$layout, "master", sector),
		                 if (length(rd$sectors)) paste(names(rd$sectors), collapse = ", ") else "none"),
		         "  Why: the codes to seed are the ones the sector's master registers.\n",
		         "  Fix: pass one of those sectors, or write the sector's master first.")
	}
	if (!isTRUE(info$ok)) {
		y <- .dw_reg_yaml(file.path(dir, info$file))
		why <- if (!y$ok) sprintf("it does not parse%s: %s", if (is.na(y$line)) "" else sprintf(" (line %d)", y$line), y$why)
		       else "it is not a map of keys (its sector-wide fields, defaults, uses, indicators)"
		stop_env(sprintf("%s cannot be read, so its codes are not known: %s.\n", info$file, sub("[.]$", "", why)),
		         "  Why: the codes to seed are the ones the sector's master registers.\n",
		         "  Fix: correct the master; dw_indicator_register() reports the same problem.")
	}

	cut_rx <- "(\\.\\.\\.|\u2026)$"
	registered <- names(rd$entries)
	low <- tolower(registered)
	keys <- ref$table[[ref$key]]
	kept_why <- "the deep dive exists; overwrite = TRUE replaces it"
	files <- list()
	vals <- list()
	bad <- character(0)
	todo <- list()
	add_file <- function(code, rel, status, n, why) {
		files[[code]] <<- list(indicator = code, file = rel, status = status, values = as.integer(n), why = why)
	}
	for (code in unique(info$codes)) {
		rel <- .dw_reg_path(sch$layout, "deep_dive", sector, code)
		path <- file.path(dir, rel)
		skip <- if (code %in% rd$unregistered$indicator) {
			"it is in more than one sector master, so it is not registered"
		} else if (!grepl("^[A-Za-z0-9_-]{1,46}$", code)) {
			"it is not a valid code, so it cannot name its deep-dive file"
		} else if (sum(low == tolower(code)) > 1L) {
			sprintf("it differs from %s only by case, so on Windows their deep dives would be one file",
			        paste(setdiff(registered[low == tolower(code)], code), collapse = ", "))
		} else {
			NA_character_
		}
		if (!is.na(skip)) { add_file(code, rel, "skipped", 0L, skip); next }
		j <- match(code, keys)
		if (is.na(j)) { add_file(code, rel, "skipped", 0L, sprintf("the reference %s does not have it", reference)); next }
		if (dir.exists(path)) { add_file(code, rel, "skipped", 0L, sprintf("%s is a folder, not a deep dive", rel)); next }
		exists <- file.exists(path)
		keep <- exists && !overwrite
		items <- list()
		for (f in fields) {
			tvs <- vapply(f$columns, function(cn) { x <- ref$table[[cn]][j]; if (is.na(x)) "" else x }, "", USE.NAMES = FALSE)
			tv <- tvs[1]
			where <- paste(paste0(reference, ".", f$columns), collapse = ", ")
			why <- NA_character_
			if (!any(nzchar(tvs))) {
				tv <- ""
				why <- "not set in the reference"
			} else if (keep) {
				why <- kept_why
			} else if (!all(vapply(tvs[-1], .dw_reg_same, NA, tv = tv, type = f$type))) {
				# The register compares the field with each column: one value cannot match both.
				tv <- paste(tvs, collapse = " | ")
				why <- sprintf("the reference's columns %s do not hold the same value", where)
			} else if (grepl(cut_rx, tv)) {
				ending <- regmatches(tv, regexpr(cut_rx, tv))
				why <- sprintf("cut short in the reference (it ends in \"%s\")", ending)
				items[[length(items) + 1L]] <- list(seg = f$seg, note = sprintf(
					"the reference's text (%s) is cut short: it ends in \"%s\", so it was not copied. Set it here from the full text.",
					where, ending))
			} else {
				sc <- .dw_reg_seed_scalar(tv, f)
				if (!is.null(sc$problem)) {
					bad <- c(bad, sprintf("%s: `%s` (%s) is \"%s\", which %s", code, f$path, where, tv, sc$problem))
					why <- sc$problem
				} else {
					items[[length(items) + 1L]] <- list(seg = f$seg, yaml = sc$yaml)
				}
			}
			vals[[length(vals) + 1L]] <- list(indicator = code, field = f$path, reference = where, value = tv,
			                                  copied = is.na(why), why = why)
		}
		if (keep) { add_file(code, rel, "kept", 0L, kept_why); next }
		n <- sum(vapply(items, function(it) !is.null(it$yaml), NA))
		if (n == 0L) {
			add_file(code, rel, "skipped", 0L, sprintf("the reference %s has no value to copy for it", reference))
			next
		}
		e <- rd$entries[[code]]
		nm <- .dw_reg_merge(.dw_reg_leaf(e$own, "name"), .dw_reg_leaf(info$defaults, "name"))
		name <- if (.dw_reg_is_scalar(nm) && !is.na(nm) && nzchar(trimws(as.character(nm)))) .dw_reg_norm(as.character(nm)) else NA_character_
		todo[[code]] <- list(rel = rel, path = path, exists = exists,
		                     lines = c(.dw_reg_seed_header(code, name, ref, day, rel, sch$base), .dw_reg_seed_body(items)))
		add_file(code, rel, if (exists) "overwritten" else "written", n, NA_character_)
	}
	if (length(bad)) {
		shown <- utils::head(bad, 25L)
		stop_env(sprintf("%d value(s) of the reference %s do not read as their field's type, so no deep dive was written:\n", length(bad), reference),
		         paste0("  - ", shown, collapse = "\n"),
		         if (length(bad) > 25L) sprintf("\n  - and %d more", length(bad) - 25L) else "", "\n",
		         "  Why: the register would not read such a value, and a column of them means the schema and the reference disagree on what it holds.\n",
		         "  Fix: correct the field's `type:` or `compare:` in ", sch$file, ", or the reference in ", ref$file, ".")
	}

	written <- character(0)
	sfolder <- .dw_reg_folder(sch$layout, "deep_dive", sector)
	sdir <- if (nzchar(sfolder)) file.path(dir, sub("/$", "", sfolder)) else dir
	if (length(todo) && !dir.exists(sdir) && !dir.create(sdir, recursive = TRUE, showWarnings = FALSE)) {
		stop_env(sprintf("Cannot create %s, so no deep dive was written.\n", sfolder),
		         "  Fix: check that the metadata folder can be written to, then run again.")
	}
	for (code in names(todo)) {
		t <- todo[[code]]
		bytes <- charToRaw(enc2utf8(paste0(paste(t$lines, collapse = "\n"), "\n")))
		old <- if (t$exists) tryCatch(readBin(t$path, "raw", file.size(t$path)), error = function(e) NULL)
		if (!is.null(old) && identical(old, bytes)) {
			files[[code]]$status <- "unchanged"
			next
		}
		ok <- tryCatch(.dw_reg_write_bytes(t$path, bytes), error = conditionMessage, warning = conditionMessage)
		if (!isTRUE(ok)) {
			stop_env(sprintf("Cannot write %s: %s\n", t$rel, ok),
			         sprintf("  Why: %s.\n", if (length(written)) paste("written before it:", paste(written, collapse = ", ")) else "nothing was written before it"),
			         "  Fix: check that the folder can be written to, then run again: a file written already is kept, unless overwrite = TRUE.")
		}
		written <- c(written, t$rel)
	}

	col_of <- function(x, k, type) vapply(x, function(r) r[[k]], type, USE.NAMES = FALSE)
	fdf <- .dw_reg_df(list(indicator = col_of(files, "indicator", ""), file = col_of(files, "file", ""),
	                       status = col_of(files, "status", ""), values = col_of(files, "values", 0L),
	                       why = col_of(files, "why", "")), length(files))
	vdf <- .dw_reg_df(list(indicator = col_of(vals, "indicator", ""), field = col_of(vals, "field", ""),
	                       reference = col_of(vals, "reference", ""), value = col_of(vals, "value", ""),
	                       copied = col_of(vals, "copied", NA), why = col_of(vals, "why", "")), length(vals))
	if (v) {
		st <- table(factor(fdf$status, levels = c("written", "overwritten", "unchanged", "kept", "skipped")))
		st <- st[st > 0L]
		nv <- sum(fdf$values[fdf$status %in% c("written", "overwritten")])
		not <- vdf$why[!vdf$copied & vdf$why != kept_why]
		not <- sub(" \\(it ends in .*$", "", not)
		nt <- table(not)
		.dw_msg(fn, sprintf("%s from the reference %s (%s), %d field(s), %d code(s): %s; %d value(s) written.",
		                    .dw_reg_folder(sch$layout, "deep_dive", sector), reference, ref$file, length(fields), nrow(fdf),
		                    if (length(st)) paste(sprintf("%d %s", as.integer(st), names(st)), collapse = ", ") else "no code",
		                    nv),
		        if (length(nt)) paste0("\n  not copied: ", paste(sprintf("%d %s", as.integer(nt), names(nt)), collapse = ", ")) else "",
		        if (any(fdf$status == "kept")) "\n  kept: a deep dive that exists is the owners'; overwrite = TRUE replaces it." else "",
		        if (length(written)) paste0("\n  Next: dw_indicator_register(write = TRUE) checks the register and rebuilds ", sch$base, "generated/.") else "",
		        v = v)
	}
	invisible(list(files = fdf, values = vdf, written = written, dir = dir))
}
