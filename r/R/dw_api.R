#-------------------------------------------------------------------
# 00_functions/dw_api.R
# Purpose: Uniform mode-aware wrapper around external API fetches.
#          Companion to dw_io.R. Sector scripts call dw_api_fetch()
#          instead of fromJSON / readSDMX / wbstats::wb_data / httr::GET /
#          httr::POST directly. The wrapper:
#            - Producer session: call the API once and freeze the answer in
#              the deposit (via dw_save -> Z: mirror + provenance sidecar)
#            - Every session: read the frozen copy, after checking that it is
#              the file its record describes and that it answers this request
#            - Reviewer session: never call the API; without a copy, stop
#              (via .dw_require_no_api())
#
# A frozen fetch is a dated input, kept so that a result can be reproduced.
# It is not a cache kept for speed.
#
# Layout in the deposit:
#   teamsRawData/_apis/<api>/<fetch_key>.<ext>
#   teamsRawData/_apis/<api>/<fetch_key>.<ext>.provenance.json
#
# <ext> is a format R, Python and Stata share: .csv or .tsv for a table;
# .json or .txt, the text as the source sent it, for the rest.
#
# A frozen fetch never expires. Only a producer's `overwrite = TRUE` replaces
# one; the Database Manager decides when.
#
# Mode is a SESSION property (set in user_config.yml -> dw_mode, read by
# profile_DW-Production.R). dw_api_fetch has no `mode` argument.
#
# Public entry points:
#   dw_api_fetch(api, fetch_key, ..., overwrite = FALSE)
#   dw_api_inventory(api = NULL)          # list the frozen fetches of an api
#
# Supported `api` values (from cross-sector audit 2026-05-23):
#   "uis"            UNESCO UIS indicators / generic JSON endpoints
#   "sdmx"           SDMX data fetch via rsdmx (any provider + flowRef)
#   "sdmx_codelist"  SDMX codelist GET + JSON parse to (code, name, description)
#   "wb"             World Bank wbstats::wb_data
#   "ilo"            ILO SDMX via rsdmx (provider = "ILO")
#   "unsd_sdg"       UNSD SDG API: httr::POST with form-encoded seriesCodes
#   "github_raw"     Pinned-commit raw.githubusercontent.com fetch
#   "http"           Generic HTTP GET returning text
#   "json_get"       Generic JSON GET -> parsed object
#   "csv"            Flat CSV-at-a-URL: SDMX REST-CSV, Data360, ILOSTAT rplumber
#-------------------------------------------------------------------

# ============================================================================
# Where a frozen copy is
# ============================================================================

#' Sandbox path of the frozen copy of an API fetch
#'
#' Internal. Builds its path under `teamsRawData/_apis/<api>/`.
#'
#' @param api Character. API identifier (see file header for supported
#'   values).
#' @param fetch_key Character. Short snake_case identifier; becomes the
#'   file name, without its extension.
#' @param ext Character. File extension. Default `"csv"`.
#'
#' @return Character path under the sandbox raw-data root.
#'
#' @keywords internal
#' @noRd
.dw_api_cache_path <- function(api, fetch_key, ext = "csv") {
	root <- .try_get("teamsRawData")
	if (is.na(root)) {
		stop("[cso_toolkit.dw_api] teamsRawData global is not set.\n  This usually means profile_<repo>.R has not been sourced yet.\n  Fix: source('profile_<repo>.R') first, or set teamsRawData <- '/path/to/raw' explicitly.",
		     call. = FALSE)
	}
	file.path(root, "_apis", api, paste0(fetch_key, ".", ext))
}

# Key substrings that mark a credential; the same list as Python's
# _REDACT_SUBSTRINGS (dw_api.py).
.DW_REDACT_SUBSTRINGS <- c("token", "auth", "password", "passwd", "secret",
                           "api_key", "apikey", "client_secret", "headers", "cookie",
                           "bearer", "private", "credential")

#' A URL without the credentials in it
#'
#' `user:password@` and the value of a query item that names a key, a
#' signature or another credential become `<redacted>`. Text that is not a
#' URL is returned as it is.
#' @keywords internal
#' @noRd
.dw_redact_url <- function(s) {
	url <- !is.na(s) & grepl("^[A-Za-z][A-Za-z0-9+.-]*://", s)
	for (i in which(url)) {
		u <- sub("^([^/]*://)[^/?#]*@", "\\1<redacted>@", s[[i]])
		at <- regexpr("?", u, fixed = TRUE)
		if (at > 0) {
			query <- substring(u, at + 1L)
			hash <- regexpr("#", query, fixed = TRUE)
			tail <- if (hash > 0) substring(query, hash) else ""
			if (hash > 0) query <- substr(query, 1L, hash - 1L)
			items <- strsplit(query, "&", fixed = TRUE)[[1]]
			key <- sub("=.*$", "", items)
			name <- vapply(key, .dw_url_decode, "", USE.NAMES = FALSE)
			hit <- grepl("=", items, fixed = TRUE) &
				(.dw_redact_hit(name) | tolower(name) %in% c("key", "sig", "pwd"))
			items[hit] <- paste0(key[hit], "=<redacted>")
			u <- paste0(substr(u, 1L, at), paste(items, collapse = "&"), tail)
		}
		s[[i]] <- u
	}
	s
}

#' A percent-encoded name, decoded; as it is when it does not decode
#' @keywords internal
#' @noRd
.dw_url_decode <- function(s) {
	out <- tryCatch(suppressWarnings(utils::URLdecode(s)), error = function(e) s)
	if (length(out) == 1L && !is.na(out) && validUTF8(out)) out else s
}

#' Replace credential values with "<redacted>"
#'
#' Internal. The fetch arguments go into the copy's provenance sidecar;
#' a value whose name (case-insensitive) contains one of
#' `.DW_REDACT_SUBSTRINGS` is replaced with `"<redacted>"`, at any depth, and
#' so is a credential inside a URL.
#' The R counterpart of Python's `_redact_sensitive()`. A named atomic
#' vector becomes a list, so that the record keeps the names; an object that
#' has no form in JSON is kept as its class.
#'
#' @param x Usually the list of fetch arguments.
#' @return `x` with credential values replaced.
#' @keywords internal
#' @noRd
.dw_redact_sensitive <- function(x) {
	if (is.null(x)) return(x)
	if (!is.atomic(x) && (!is.list(x) || is.object(x))) return(paste0("<", class(x)[[1]], ">"))
	if (is.atomic(x) && !is.null(names(x)) && length(x) > 0) x <- as.list(x)
	if (is.character(x)) return(.dw_redact_url(x))
	if (!is.list(x) || length(x) == 0) return(x)
	nm <- names(x)
	for (i in seq_along(x)) {
		if (!is.null(nm) && .dw_redact_hit(nm[[i]])) {
			x[i] <- list("<redacted>")
		} else if (!is.null(x[[i]])) {
			x[i] <- list(.dw_redact_sensitive(x[[i]]))
		}
	}
	x
}

#' Which names look like credentials
#'
#' @param keys Character vector of argument or list names.
#' @return Logical, one per name: `TRUE` when the name, lower-cased, contains
#'   one of `.DW_REDACT_SUBSTRINGS`, or ends in `key` or `signature`; a hyphen
#'   counts as an underscore, and "author" is not "auth". The name `key` alone
#'   is not one: it is an argument of the SDMX sources. `NA` names give `FALSE`.
#' @keywords internal
#' @noRd
.dw_redact_hit <- function(keys) {
	k <- gsub("author(?!i[sz])", "", gsub("-", "_", tolower(keys), fixed = TRUE), perl = TRUE)
	vapply(k, function(s) !is.na(s) && (endsWith(s, "key") && s != "key" || endsWith(s, "signature") ||
	                                    any(vapply(.DW_REDACT_SUBSTRINGS, grepl, logical(1), x = s, fixed = TRUE))),
	       logical(1), USE.NAMES = FALSE)
}

#' Canonical path of the frozen copy of an API fetch
#'
#' Internal. Mirrors [.dw_api_cache_path()] but resolves against
#' `teamsRawDataCanonical` (the read-side fallback for reviewers).
#'
#' @param api Character. API identifier.
#' @param fetch_key Character. The file name, without its extension.
#' @param ext Character. File extension. Default `"csv"`.
#'
#' @return Character path under the canonical raw-data root.
#'
#' @keywords internal
#' @noRd
.dw_api_canonical_cache_path <- function(api, fetch_key, ext = "csv") {
	root <- .try_get("teamsRawDataCanonical")
	if (is.na(root)) {
		stop("[cso_toolkit.dw_api] teamsRawDataCanonical global is not set.\n  Reviewer-mode reads fall back to this canonical root when the sandbox has no frozen copy.\n  Fix: set teamsRawDataCanonical to the read-only Teams root that holds the deposit's _apis/ folder.",
		     call. = FALSE)
	}
	file.path(root, "_apis", api, paste0(fetch_key, ".", ext))
}

#' Stop: this session may not call the API
#'
#' Internal. R analogue of Python's `_dw_require_no_api()`. It used to call
#' `dw_require_no_api(api_name =, reason =)`, which only a profile defines,
#' and as `function(context = NULL)`: without a profile the stop said
#' "could not find function", with one "unused arguments" (#190).
#'
#' @param why What the session lacks, from `.dw_live_refusal()`.
#' @keywords internal
#' @noRd
.dw_require_no_api <- function(api_name, reason, why = "Reviewer mode") {
	.dw_stop("NETWORK_NOT_ALLOWED", paste0(
		"[cso_toolkit.dw_api] ", why, " forbids live API calls.\n",
		"  Call:   ", api_name, "\n",
		"  Why: ", reason, "\n",
		"  Fix:\n",
		"    1. The expected workflow is that a Database Manager has already frozen the answer under teamsRawDataCanonical/_apis/. Verify the file exists at the path above.\n",
		"    2. If you ARE the producer, set dw_mode: producer in user_config.yml and re-source the profile, which also sets dw_apis_allowed."))
}

# ============================================================================
# What each source is asked for (#307, #607)
# ============================================================================

# The arguments of each source that say what is asked for, with the default
# the fetcher uses when the call leaves one out: NA for none, "<default>" for
# one worked out from today's date. Python and Stata have the same table; the
# list is conformance/fetch_arguments.json, and
# conformance/tests/test_fetch_arguments.py compares them.
.dw_fetch_args <- list(
	uis           = c(endpoint = "indicators", params = NA),
	sdmx          = c(providerId = NA, flowRef = NA, key = NA, version = NA, start = NA, end = NA),
	sdmx_codelist = c(agency = NA, codelist = NA, version = "1.0"),
	wb            = c(indicator = NA, start_date = "2000", end_date = "<default>", country = "countries_only"),
	ilo           = c(flowRef = NA, key = NA, version = "1.0", start = NA, end = NA),
	unsd_sdg      = c(series_codes = NA, endpoint = "https://unstats.un.org/SDGAPI/v1/sdg/Series/DataCSV"),
	github_raw    = c(owner_repo = NA, ref = "main", path = NA),
	http          = c(url = NA),
	json_get      = c(url = NA),
	csv           = c(url = NA)
)

# How the request travels, not what is asked for.
.dw_fetch_transport <- c("timeout", "config", "headers")

#' The request arguments of a source, with their defaults
#'
#' The table above or, for a source of the caller's own (`fetch =`, #608), the
#' names of its `request`, which have no defaults.
#' @keywords internal
#' @noRd
.dw_fetch_spec <- function(api, args) {
	spec <- .dw_fetch_args[[api]]
	if (!is.null(spec) || !length(args)) return(spec)
	k <- names(args)[!names(args) %in% .dw_fetch_transport & !.dw_redact_hit(names(args))]
	stats::setNames(rep(NA_character_, length(k)), k)
}

#' A value of a request as text
#'
#' The rule is the same in Python: text as it is, `true` and `false`, numbers
#' with up to 15 digits, dates in ISO 8601, and the class of anything else in
#' angle brackets.
#' @return Character vector, one per element.
#' @keywords internal
#' @noRd
.dw_request_text <- function(x) {
	out <- if (inherits(x, "Date")) format(x, "%Y-%m-%d")
	       else if (inherits(x, "POSIXt")) .dw_iso(x)
	       else if (is.factor(x) || inherits(x, "integer64")) as.character(x)
	       else if (is.logical(x)) c("false", "true")[x + 1L]
	       else if (is.numeric(x)) sprintf("%.15g", x)
	       else if (is.character(x)) .dw_redact_url(enc2utf8(as.character(x)))
	       else return(paste0("<", class(x)[[1]], ">"))
	out[is.na(x)] <- "NA"
	out
}

#' One argument as named entries of text
#'
#' A named list or vector gives one entry per name (`params.indicator`), an
#' unnamed one gives its values in order under the argument's own name. A
#' credential, by its name, gives none.
#' @return Named list of character vectors.
#' @keywords internal
#' @noRd
.dw_request_flatten <- function(x, name) {
	if (is.null(x)) return(list())
	plain <- is.atomic(x) || (is.list(x) && !is.object(x))
	if (!plain) return(stats::setNames(list(paste0("<", class(x)[[1]], ">")), name))
	if (!length(x)) return(list())
	nm <- names(x)
	if (is.atomic(x) && is.null(nm)) return(stats::setNames(list(.dw_request_text(x)), name))
	out <- list()
	for (i in seq_along(x)) {
		el <- x[[i]]
		named <- !is.null(nm) && !is.na(nm[[i]]) && nzchar(nm[[i]])
		if (named && .dw_redact_hit(nm[[i]])) next
		sub <- if (named) .dw_request_flatten(el, paste0(name, ".", nm[[i]]))
		       else if (is.atomic(el) && is.null(names(el))) .dw_request_flatten(el, name)
		       else .dw_request_flatten(el, paste0(name, ".", i))
		for (k in names(sub)) out[[k]] <- c(out[[k]], sub[[k]])
	}
	out
}

# Texts that stand for something other than a value. Any other text in angle
# brackets is the class of an object that has no text.
.dw_request_marks <- c("<default>", "<none>", "<redacted>")
.dw_is_opaque <- function(v) grepl("^<[^<>]+>$", v) & !v %in% .dw_request_marks

#' Is this source's copy text, kept as it was sent?
#' @keywords internal
#' @noRd
.dw_fetch_is_text <- function(api, ext) {
	api %in% c("http", "json_get") | (identical(api, "github_raw") & ext %in% c("json", "txt"))
}

#' The arguments of a call that are neither part of the request nor of how it
#' travels: options for the library that reads the answer
#' @keywords internal
#' @noRd
.dw_fetch_extra <- function(api, args) {
	args[!names(args) %in% c(names(.dw_fetch_spec(api, args)), .dw_fetch_transport) & !.dw_redact_hit(names(args))]
}

#' Are the call's other arguments part of the request?
#'
#' Not for a text copy, whose reading options apply on every read; but what
#' `http` passes on to httr, such as `query`, changes the answer.
#' @keywords internal
#' @noRd
.dw_is_request_extra <- function(api, text) !text || identical(api, "http")

#' The request of a call, in the form the three languages share
#'
#' An argument that has a default and is passed as `NULL` is `"<none>"`: the
#' fetcher then sends none.
#'
#' @param api,args The source, and the arguments the call passed to it.
#' @param text Logical. The copy is text: its reading options apply on every
#'   read, so they are not part of the request.
#' @param lang `"r"`, or the language of the record the arguments come from.
#'   An option of a language's own library is kept under `r:<name>`.
#' @return Named list of character vectors, in byte order of the names.
#' @keywords internal
#' @noRd
.dw_fetch_request <- function(api, args, text = FALSE, lang = "r") {
	spec <- .dw_fetch_spec(api, args)
	out <- list()
	for (k in names(spec)) {
		got <- .dw_request_flatten(args[[k]], k)
		if (!length(got) && !is.na(spec[[k]])) {
			none <- k %in% names(args) && !identical(spec[[k]], "<default>")
			got <- stats::setNames(list(if (none) "<none>" else unname(spec[[k]])), k)
		}
		out <- c(out, got)
	}
	if (.dw_is_request_extra(api, text)) {
		extra <- .dw_fetch_extra(api, args)
		for (k in names(extra)) out <- c(out, .dw_request_flatten(extra[[k]], paste0(lang, ":", k)))
	}
	if (length(out)) out[order(names(out), method = "radix")] else out
}

#' SHA-256 of a request: one line `name<TAB>value` for each value
#' @keywords internal
#' @noRd
.dw_request_sha256 <- function(request) {
	esc <- function(s) gsub("\n", "\\n", gsub("\t", "\\t", gsub("\\", "\\\\", s, fixed = TRUE), fixed = TRUE), fixed = TRUE)
	lines <- unlist(lapply(names(request), function(k) paste0(esc(k), "\t", esc(request[[k]]), "\n")))
	digest::digest(charToRaw(enc2utf8(paste(lines, collapse = ""))), algo = "sha256", serialize = FALSE)
}

#' The request in a record, in the shared form
#'
#' A record written before v0.21.0 has the arguments (`fetch_args`) and not
#' the request, so the request is worked out from them. Before v0.21.0 a
#' record did not say which language wrote it, so an option of a library
#' cannot be told apart: it goes under `?:<name>`.
#' @return Named list, or `NULL` when the record does not hold the request.
#' @keywords internal
#' @noRd
.dw_record_request <- function(rec, api, text = FALSE) {
	meta <- if (is.list(rec$metadata)) rec$metadata else list()
	if (is.list(meta$request) && !is.null(names(meta$request))) {
		out <- lapply(meta$request, function(v) as.character(unlist(v)))
		# Before v0.22.0 `country` was an option of R's library.
		if (identical(api, "wb") && !"country" %in% names(out)) names(out)[names(out) == "r:country"] <- "country"
		return(out[order(names(out), method = "radix")])
	}
	args <- meta$fetch_args
	if (is.character(args) && length(args) == 1L) {
		# Stata before v0.21.0: one line of text.
		m <- if (identical(api, "github_raw")) regmatches(args, regexec("^owner_repo=(.*), ref=(.*), path=(.*)$", args))[[1]]
		     else if (identical(api, "csv")) regmatches(args, regexec("^url=(.*)$", args))[[1]]
		     else character(0)
		if (length(m) < 2L) return(NULL)
		args <- as.list(stats::setNames(m[-1], if (identical(api, "csv")) "url" else c("owner_repo", "ref", "path")))
	}
	if (!is.list(args) || is.null(names(args)) || is.null(.dw_fetch_args[[api]])) return(NULL)
	lang <- if (is.list(rec$written_with)) tolower(.dw_str1(rec$written_with$language)) else NA
	out <- .dw_fetch_request(api, args, text, lang = if (is.na(lang)) "?" else lang)
	# Python before v0.22.0 also returned the World Bank's groups of countries.
	if (identical(api, "wb") && is.null(args$country)) out$country <- NULL
	out
}

#' The values of an argument that a call gave several times, in an old record
#'
#' Before v0.21.0 `list(indicator = "A", indicator = "B")` reached the record
#' as `indicator` and `indicator.1`, the names JSON made unique. The request
#' has one name with its values in order, so they are put together again. A
#' name that the call itself gives (`indicator.1`) stays apart.
#' @keywords internal
#' @noRd
.dw_join_repeats <- function(frozen, asked) {
	for (k in intersect(names(frozen), names(asked))) {
		i <- 1L
		while ((n <- paste0(k, ".", i)) %in% names(frozen) && !n %in% names(asked)) {
			frozen[[k]] <- c(frozen[[k]], frozen[[n]]); frozen[[n]] <- NULL
			i <- i + 1L
		}
	}
	frozen
}

#' Are two values of a request the same?
#' @param old The record is from before v0.21.0, when R wrote numbers with four
#'   decimals: two numbers that agree so far are the same.
#' @keywords internal
#' @noRd
.dw_same_values <- function(a, b, old = FALSE) {
	a <- as.character(a); b <- as.character(b)
	if (identical(a, b)) return(TRUE)
	if (!old || !length(a) || length(a) != length(b)) return(FALSE)
	x <- suppressWarnings(as.numeric(a)); y <- suppressWarnings(as.numeric(b))
	all(a == b | (!is.na(x) & !is.na(y) & abs(x - y) <= 5.001e-5))
}

#' The argument an entry of a request comes from
#'
#' `params` for `params.indicator`. A name can itself hold a dot (rsdmx's
#' `key.mode`), so the longest of the names in `known` that fits is taken.
#' @keywords internal
#' @noRd
.dw_arg_name <- function(entry, known) {
	vapply(sub("^[a-z?]+:", "", entry), function(n) {
		fits <- known[n == known | startsWith(n, paste0(known, "."))]
		if (length(fits)) fits[[which.max(nchar(fits))]] else sub("\\..*$", "", n)
	}, "", USE.NAMES = FALSE)
}

#' Compare a call with the record of the frozen copy it reads
#'
#' Stops when the copy is not the file its record describes, or when the call
#' asks for something other than what was frozen.
#' @param path The copy that will be read.
#' @param ignore Names of arguments to leave out of the comparison.
#' @return The record, invisibly; `NULL` without one.
#' @keywords internal
#' @noRd
.dw_fetch_check <- function(api, fetch_key, path, args, ignore = NULL, text = FALSE, earlier = NULL) {
	what <- paste0(api, "/", fetch_key)
	# `earlier` is the copy fetched_at chose (.dw_fetch_versions()): its record
	# is used, whichever file holds the bytes.
	sidecar <- paste0(if (is.null(earlier)) path else earlier$path, ".provenance.json")
	rec <- if (is.null(earlier)) .dw_read_record(path) else earlier$rec
	if (is.null(rec)) {
		.dw_warn("FETCH_NO_RECORD", "dw_api_fetch",
		         sprintf("The frozen copy of %s has no provenance record%s.", what,
		                 if (file.exists(sidecar)) " that can be read" else ""),
		         why = "nothing says who fetched it, when, or whether it has changed since.",
		         fix = "ask the producer to fetch it again with overwrite = TRUE, which writes the record.",
		         path = path)
		return(invisible(NULL))
	}
	sha <- tolower(.dw_str1(rec$sha256))
	if (!is.na(sha) && !identical(tolower(.dw_sha256_file(path)), sha) && !sha %in% .dw_sha256_eol_variants(path)) {
		.dw_warn("FETCH_COPY_CHANGED", "dw_api_fetch",
		         sprintf("The frozen copy of %s is not the file its record describes: the SHA-256 differs.", what),
		         why = "the file was edited by hand, damaged, or written only in part, so it is no longer what the source sent.",
		         fix = if (is.null(earlier) || earlier$current) "put the original file back, or, as the producer, fetch it again with overwrite = TRUE."
		               else "put the original file back; the deposit or a mirror of it can hold one.",
		         path = path)
	}

	extra <- .dw_fetch_extra(api, args)
	spec <- .dw_fetch_spec(api, args)
	asks <- args[names(args) %in% names(spec)]
	if (.dw_is_request_extra(api, text)) asks <- c(asks, extra)
	defaults <- spec
	defaults <- names(defaults)[!is.na(defaults) & defaults != "<default>"]
	if (!any(lengths(asks) > 0L | names(asks) %in% defaults)) return(invisible(rec))

	frozen <- .dw_record_request(rec, api, text)
	if (is.null(frozen)) {
		.dw_warn("FETCH_REQUEST_NOT_COMPARED", "dw_api_fetch",
		         sprintf("The record of %s does not hold the request in a form that can be compared, so the copy is read without the check.", what),
		         why = "if this call asks for something else than what was frozen, nothing says so.",
		         fix = "check the record's metadata by eye; a copy fetched with v0.21.0 or later holds the request.",
		         path = path)
		return(invisible(rec))
	}
	asked <- .dw_fetch_request(api, args, text)
	old <- is.null(rec$metadata$request)
	if (old) frozen <- .dw_join_repeats(frozen, asked)

	# An option of a library is compared only with one of the same language.
	other <- function(x) names(x)[grepl("^[a-z?]+:", names(x)) & !startsWith(names(x), "r:")]
	# The names of an own source's request are the caller's: all are compared.
	own <- is.null(.dw_fetch_args[[api]])
	skipped <- if (own) character(0) else other(frozen)
	mine <- if (is.list(rec$written_with)) identical(.dw_str1(rec$written_with$language), "R") else FALSE
	if (!mine && !own) skipped <- c(skipped, names(asked)[startsWith(names(asked), "r:")])
	# Before v0.21.0 a record kept the values of a named vector and not the
	# names.
	for (k in if (!own) names(spec)) {
		if (k %in% names(frozen) && any(startsWith(names(asked), paste0(k, ".")))) {
			skipped <- c(skipped, k, names(asked)[startsWith(names(asked), paste0(k, "."))])
		}
	}
	# The class of an object says too little to compare, and an old record can
	# have hidden a value that is no credential ("author").
	for (k in setdiff(intersect(names(frozen), names(asked)), skipped)) {
		if (identical(as.character(frozen[[k]]), as.character(asked[[k]])) && any(.dw_is_opaque(frozen[[k]])) ||
		    old && "<redacted>" %in% frozen[[k]]) skipped <- c(skipped, k)
	}
	bare <- function(n) if (own) n else sub("^[a-z?]+:", "", n)
	base <- function(n) .dw_arg_name(n, union(names(spec), names(args)))
	left_out <- function(n) bare(n) %in% ignore | base(n) %in% ignore
	keys <- sort(setdiff(union(names(frozen), names(asked)), skipped), method = "radix")
	keys <- keys[!left_out(keys)]
	# Before v0.23.0 a World Bank record had `country` only when the call did.
	if (identical(api, "wb") && is.null(frozen$country) && is.null(args$country)) keys <- setdiff(keys, "country")
	differ <- keys[!vapply(keys, function(k) .dw_same_values(frozen[[k]], asked[[k]], old), NA)]
	if (length(differ)) {
		show <- function(v) {
			if (!length(v)) return("(not given)")
			if (identical(v, "<default>")) return("(left to its default)")
			if (identical(v, "<none>")) return("(none)")
			s <- paste(v, collapse = ", ")
			if (nchar(s) > 80) paste0(substr(s, 1, 77), "...") else s
		}
		said <- vapply(differ, function(k) sprintf("%s: frozen %s, asked %s", if (own) k else sub("^r:", "", k),
		                                           show(frozen[[k]]), show(asked[[k]])), "")
		.dw_warn("FETCH_REQUEST_DIFFERS", "dw_api_fetch",
		         sprintf("The call asks %s for something other than what is frozen under the key %s. %s.",
		                 api, fetch_key, paste(said, collapse = "; ")),
		         why = "the copy answers the request it was made with, so reading it here would give the wrong data without a word.",
		         fix = sprintf("give the new request a new fetch_key; or, as the producer, replace the copy with overwrite = TRUE. An argument that is meant to change from run to run can be left out of the check: ignore_args = \"%s\".",
		                       base(differ[[1]])),
		         path = path)
	}
	skipped <- unique(skipped[!left_out(skipped)])
	if (length(skipped)) {
		.dw_warn("FETCH_REQUEST_NOT_COMPARED", "dw_api_fetch",
		         sprintf("Part of the request of %s was not compared with this call: %s.", what,
		                 paste(unique(bare(skipped)), collapse = ", ")),
		         why = "an object that has no text cannot be compared; nor can an option in a record that another language, or a version before v0.21.0, wrote.",
		         fix = "check them by eye in the record's metadata; ignore_args leaves them out of the check, and this message with them.",
		         path = path)
	}
	invisible(rec)
}

# ============================================================================
# The copy on disk
# ============================================================================

# A copy in one of these was readable in one language only (before v0.21.0).
.dw_fetch_closed_ext <- c("rds", "rdata", "rda", "pkl", "pickle")

#' The extensions a source's copy can have, the first being the usual one
#'
#' `github_raw` goes by the file asked for; a call that does not name it can
#' find any of the four.
#' @keywords internal
#' @noRd
.dw_fetch_exts <- function(api, args = list()) {
	if (identical(api, "github_raw")) {
		path <- args$path
		if (is.null(path)) return(c("csv", "tsv", "json", "txt"))
		ext <- tolower(tools::file_ext(as.character(path)[[1]]))
		return(if (ext %in% c("csv", "tsv", "json")) ext else "txt")
	}
	switch(api, http = "txt", json_get = "json", "csv")
}

#' Check `ext`, or work it out
#' @keywords internal
#' @noRd
.dw_fetch_ext <- function(api, ext, args) {
	usual <- .dw_fetch_exts(api, args)
	if (is.null(ext)) return(usual)
	ext <- sub("^\\.", "", tolower(ext))
	if (ext %in% .dw_fetch_closed_ext) {
		stop(sprintf(
			"[cso_toolkit.dw_api_fetch] ext = \"%s\" is not used for a frozen fetch.\n  Why: only one language can read it, and a frozen fetch is for R, Python and Stata alike.\n  Fix: drop ext; %s is kept as .%s.",
			ext, api, paste(usual, collapse = ", .")), call. = FALSE)
	}
	as_text <- function(e) .dw_fetch_is_text(api, e)
	if (!ext %in% usual && (as_text(ext) || all(as_text(usual)))) {
		stop(sprintf(
			"[cso_toolkit.dw_api_fetch] ext = \"%s\": what this call asks %s for is kept as .%s.\n  Fix: drop ext.",
			ext, api, paste(usual, collapse = ", .")), call. = FALSE)
	}
	ext
}

#' Text of a frozen fetch, for dw_save()
#' @keywords internal
#' @noRd
.dw_frozen_text <- function(text) structure(list(text = text), class = "dw_frozen_text")

#' What a text copy gives: a string, the parsed JSON, or the lines
#' @param extra Options for the reader, from the call.
#' @keywords internal
#' @noRd
.dw_fetch_parse <- function(text, api, ext, extra = list()) {
	if (identical(api, "http")) return(text)
	if (identical(ext, "json")) {
		.require("jsonlite")
		return(do.call(jsonlite::fromJSON, c(list(text), extra)))
	}
	.require("readr")
	do.call(readr::read_lines, c(list(I(text)), extra))
}

#' The three places of a frozen copy, for a producer of a project that sets `places`
#' @return [.dw_where()]'s list, or `NULL`.
#' @keywords internal
#' @noRd
.dw_fetch_at <- function(path) {
	if (identical(.dw_mode("dw_api_fetch"), "producer")) .dw_where(path, fn = "dw_api_fetch")
}

#' The file to read for a frozen copy
#'
#' With `places`, by the rule of [dw_use()]: the repository's, after the
#' deposit's was brought there when it is newer. Else the path as it is.
#' @keywords internal
#' @noRd
.dw_fetch_here <- function(path, v = FALSE) {
	at <- .dw_use_at(path, v = v)
	if (is.null(at)) path else at$path
}

#' Read a frozen copy
#'
#' @param path As [dw_use()] takes it: a reviewer's session reads the
#'   deposit's copy.
#' @keywords internal
#' @noRd
.dw_fetch_read <- function(path, api, args, d = FALSE) {
	ext <- tolower(tools::file_ext(path))
	if (!.dw_fetch_is_text(api, ext)) return(.dw_unlisted(dw_use(path, verbose = FALSE, debug = d)))
	stage <- isTRUE(.try_get("dw_autostage")) && identical(.dw_mode("dw_api_fetch"), "reviewer")
	path <- if (stage) dw_stage(path, verbose = FALSE, debug = d) else .resolve_for_read(path, fallback_canonical = TRUE)
	text <- rawToChar(readBin(path, "raw", n = file.size(path)))
	if (identical(.dw_mode("dw_api_fetch"), "reviewer")) .dw_reads_note(path, .dw_fill_z("dw_api_fetch"))
	Encoding(text) <- "UTF-8"
	.dw_fetch_parse(text, api, ext, .dw_fetch_extra(api, args))
}

#' The file a session would read, without the messages of reading it
#' @keywords internal
#' @noRd
.dw_fetch_resolved <- function(path) {
	.dw_quiet(.resolve_for_read(path, fallback_canonical = TRUE))
}

#' The file of a frozen copy: at its path or, with `places`, in the
#' repository, on Teams or on Z:
#' @return Path, or `NA` when no place has it.
#' @keywords internal
#' @noRd
.dw_fetch_there <- function(path) {
	if (file.exists(path)) return(path)
	at <- .dw_fetch_at(path)
	if (is.null(at)) return(NA_character_)
	has <- c(at$repo, at$teams, at$z)
	c(has[file.exists(has)], NA_character_)[[1]]   # FALSE for NA
}

#' Find the frozen copy: the sandbox first, then the deposit
#' @return Path, or `NA`.
#' @keywords internal
#' @noRd
.dw_fetch_find <- function(api, fetch_key, exts) {
	for (place in list(.dw_api_cache_path, .dw_api_canonical_cache_path)) {
		here <- vapply(exts, function(e) place(api, fetch_key, e), "")
		here <- here[vapply(here, function(p) !is.na(.dw_fetch_there(p)), NA)]
		if (length(here) > 1L) {
			stop(sprintf(
				"[cso_toolkit.dw_api_fetch] %s/%s has more than one frozen copy: %s.\n  Fix: say which, with ext = \"%s\".",
				api, fetch_key, paste(basename(here), collapse = ", "), names(here)[[1]]), call. = FALSE)
		}
		if (length(here)) return(unname(here))
	}
	NA_character_
}

#' Stop when the call passes an option that the reader of a text copy does not
#' take: ignored in silence, it would look as if it had been used
#' @keywords internal
#' @noRd
.dw_check_fetch_options <- function(api, exts, args) {
	if (length(exts) > 1L || identical(api, "http") || !.dw_fetch_is_text(api, exts)) return(invisible())
	takes <- if (identical(exts, "json")) c(setdiff(names(formals(jsonlite::fromJSON)), c("txt", "...")), "bigint_as_char")
	         else if (requireNamespace("readr", quietly = TRUE)) setdiff(names(formals(readr::read_lines)), "file")
	         else return(invisible())
	bad <- setdiff(names(args), c(names(.dw_fetch_args[[api]]), takes))
	if (length(bad)) {
		stop(sprintf("[cso_toolkit.dw_api_fetch] %s takes %s; got %s.\n  Fix: correct the name, or leave the argument out.",
		             api, paste(c(names(.dw_fetch_args[[api]]), takes), collapse = ", "), paste(bad, collapse = ", ")), call. = FALSE)
	}
}

#' Can this parsed JSON be written back as it was?
#'
#' `fromJSON()` gives the same thing for `"a"` and `["a"]`, so a single value
#' in a list cannot. In a column of a table it can: a column of lists stays one.
#' @return `TRUE` when a single value may have been sent as a list of one.
#' @keywords internal
#' @noRd
.dw_json_ambiguous <- function(x) {
	if (is.null(x)) return(FALSE)
	if (is.atomic(x)) return(length(x) == 1L && is.null(dim(x)))
	if (!is.data.frame(x)) return(any(vapply(x, .dw_json_ambiguous, NA)))
	any(vapply(x, function(col) is.list(col) && .dw_json_ambiguous(col), NA))
}

#' Are two parsed JSON values the same? A whole number can be an integer in one
#' and a double in the other.
#' @keywords internal
#' @noRd
.dw_same_json <- function(a, b) {
	if (is.numeric(a) && is.numeric(b)) {
		return(length(a) == length(b) && identical(dim(a), dim(b)) && identical(is.na(a), is.na(b)) &&
		       isTRUE(all.equal(as.numeric(a), as.numeric(b), tolerance = 1e-12)))
	}
	if (is.list(a) && is.list(b)) {
		return(length(a) == length(b) && identical(names(a), names(b)) && identical(class(a), class(b)) &&
		       all(vapply(seq_along(a), function(i) .dw_same_json(a[[i]], b[[i]]), NA)))
	}
	identical(a, b)
}

#' Do two results hold the same content?
#'
#' Tables by name and value, whatever the class; anything else with
#' [all.equal()].
#' @keywords internal
#' @noRd
.dw_same_content <- function(a, b) {
	if (!is.data.frame(a) || !is.data.frame(b)) return(isTRUE(all.equal(a, b, check.attributes = FALSE)))
	if (!identical(names(a), names(b)) || nrow(a) != nrow(b)) return(FALSE)
	txt <- function(v) { v <- as.character(v); v[is.na(v)] <- ""; v }
	all(vapply(seq_along(a), function(i) {
		x <- a[[i]]; y <- b[[i]]
		if (is.list(x) || is.list(y)) return(FALSE)
		if (is.numeric(x) && is.numeric(y) && !is.object(x) && !is.object(y)) {
			identical(is.na(x), is.na(y)) && isTRUE(all.equal(as.numeric(x), as.numeric(y), tolerance = 1e-12))
		} else identical(txt(x), txt(y))
	}, NA))
}

#' Read a copy from before v0.21.0, and convert it in a producer's session
#'
#' The `.rds` is read. A producer's session also writes it in the open format
#' of its source, in the producer's own folder and in no mirror, with the
#' original fetch time and request in the record. The old file is kept. If
#' the new file does not read back the same, it is removed, and the old one
#' goes on being read.
#' @param old Path of the `.rds`.
#' @param convert `FALSE`: write nothing, for [dw_use_fetch()].
#' @return The content.
#' @keywords internal
#' @noRd
.dw_fetch_old <- function(old, api, fetch_key, exts, args, ignore = NULL, d = FALSE, convert = TRUE, fn = "dw_api_fetch") {
	old <- .dw_fetch_here(old)
	path <- .dw_fetch_resolved(old)
	old_text <- length(exts) == 1L && .dw_fetch_is_text(api, exts)
	rec <- .dw_fetch_check(api, fetch_key, path, args, ignore = ignore, text = old_text)
	.dw_fetch_note(api, fetch_key, path, rec, fn = fn)
	x <- .dw_unlisted(dw_use(old, verbose = FALSE, debug = d))
	what <- sprintf("The frozen copy of %s/%s is an .rds, the format used before v0.21.0", api, fetch_key)
	if (!convert || !identical(.dw_mode("dw_api_fetch"), "producer")) {
		.dw_warn("FETCH_OLD_FORMAT", fn, paste0(what, "; it is read as it is."),
		         why = "only R can read it.",
		         fix = "ask the producer to call dw_api_fetch() for it once in R, which writes the copy in an open format.",
		         path = path)
		return(x)
	}

	# github_raw without a path: the format follows from what the .rds holds.
	ext <- if (length(exts) == 1L) exts else if (is.data.frame(x)) "csv" else if (is.character(x)) "txt" else "json"
	new <- .dw_api_cache_path(api, fetch_key, ext)
	at <- NULL
	why_not <- tryCatch({
		if (!is.null(.dw_fetch_at(new))) {
			at <- .dw_save_at(new)
			new <- at$path
		}
		if (identical(ext, "json") && .dw_json_ambiguous(x)) {
			stop("an .rds does not say whether a single value was sent as a value or as a list of one")
		}
		out <- if (is.data.frame(x) && !.dw_fetch_is_text(api, ext)) x
		       else if (identical(ext, "json")) .dw_frozen_text(as.character(jsonlite::toJSON(x, auto_unbox = TRUE, digits = NA, null = "null", na = "null")))
		       else .dw_frozen_text(if (identical(api, "http")) x else paste0(x, "\n", collapse = ""))
		meta <- if (is.list(rec$metadata)) rec$metadata else list()
		names(meta)[names(meta) == "cache_key"] <- "fetch_key"
		if (is.na(.dw_str1(meta$fetched_at))) meta$fetched_at <- .dw_str1(rec$written_at)
		# A record from before v0.21.0 can hold a credential inside a URL.
		if (!is.null(meta$fetch_args)) meta$fetch_args <- .dw_redact_sensitive(meta$fetch_args)
		request <- if (is.list(rec)) .dw_record_request(rec, api, .dw_fetch_is_text(api, ext))
		if (length(request) && is.null(meta$request) && !any(grepl(":", names(request), fixed = TRUE))) {
			meta <- c(meta, .dw_request_fields(request))
		}
		meta$converted_from <- list(file = basename(path), sha256 = .dw_sha256_file(path),
		                            user = .dw_str1(rec$user), written_at = .dw_str1(rec$written_at))
		meta$converted_at <- .dw_now_iso()
		dir.create(dirname(new), recursive = TRUE, showWarnings = FALSE)
		tmp <- paste0(new, ".tmp")
		if (inherits(out, "dw_frozen_text")) writeBin(charToRaw(enc2utf8(out$text)), tmp)
		else .write_csv(out, tmp, sep = if (identical(ext, "tsv")) "\t" else ",", compress = FALSE, dialect = "fwrite")
		.dw_commit(tmp, new, record = function() .write_provenance(new, out, fmt = ext, metadata = meta, file = tmp, at = at))
		back <- .dw_fetch_read(new, api, args, d)
		same <- if (identical(ext, "json")) .dw_same_json(x, back) else .dw_same_content(x, back)
		if (same && !is.null(at)) .dw_save_copies(at, v = FALSE)
		if (same) NULL else "the new file does not read back the same as the old one"
	}, error = function(e) conditionMessage(e))
	if (is.null(why_not)) {
		.dw_warn("FETCH_OLD_FORMAT", "dw_api_fetch",
		         sprintf("%s; it is now also kept as %s, with its original fetch time.", what, basename(new)),
		         why = "only R can read an .rds. The old file is kept.",
		         fix = if (is.null(at)) "nothing in this session; deposit the new file and its record beside the old one, for the reviewers."
		               else "nothing.",
		         path = new)
		return(back)
	}
	unlink(c(new, paste0(new, c(".tmp", ".provenance.json"))))
	.dw_warn("FETCH_OLD_FORMAT", "dw_api_fetch",
	         sprintf("%s, and could not be converted (%s); it is read as it is.", what, why_not),
	         why = "only R can read it.",
	         fix = "go on using it in R; or fetch the data again with overwrite = TRUE, which brings today's data.",
	         path = path)
	x
}

# ============================================================================
# Earlier copies: an overwrite keeps the copy it replaces (#601)
# ============================================================================

#' Every place an overwrite writes to that has a copy now, the deposit's first
#' @keywords internal
#' @noRd
.dw_fetch_places <- function(path, canonical) {
	mirrors <- .dw_remote_mirrors(path)
	places <- c(canonical, path, mirrors$teams, mirrors$z, .dw_fetch_at(path)$repo)
	places <- unique(vapply(places[!is.na(places)], .normalize_for_comparison, "", USE.NAMES = FALSE))
	places[file.exists(places)]
}

#' Drop the second copy when the new answer has the same bytes
#'
#' Its record stays, so every fetch is on file; without a record, the copy
#' itself does.
#' @keywords internal
#' @noRd
.dw_same_answer <- function(kept) {
	for (k in kept) {
		if (k$made && file.exists(paste0(k$kept, ".provenance.json")) && file.exists(k$path) && identical(tolower(.dw_sha256_file(k$path)), k$sha256)) unlink(k$kept)
	}
}

#' Are two file names one? Windows does not look at the letter case.
#' @keywords internal
#' @noRd
.dw_same_name <- function(a, b) {
	if (.Platform$OS.type == "windows") identical(tolower(a), tolower(b)) else identical(a, b)
}

#' The copies in one source's folder, current and earlier
#'
#' With `stem`, those of that file name without its extension. `path` is where the file is or, for a fetch that brought the same bytes as
#' the next one, where it would be: only its record was kept, and `there` is
#' `FALSE`.
#' @return A list with one list per copy.
#' @keywords internal
#' @noRd
.dw_fetch_versions <- function(folder, stem = NULL) {
	out <- list()
	for (current in c(TRUE, FALSE)) {
		sub <- if (current) folder else file.path(folder, .DW_KEPT_DIR)
		names <- list.files(sub)
		names <- names[!endsWith(names, ".tmp") & !dir.exists(file.path(sub, names))]
		for (name in unique(sub("\\.provenance\\.json$", "", names))) {
			path <- file.path(sub, name)
			kept <- grepl(.DW_KEPT_RE, name)
			there <- file.exists(path)
			if (if (current) !there else !kept) next
			key <- if (current) tools::file_path_sans_ext(name) else sub(.DW_KEPT_RE, "\\1", name)
			if (!is.null(stem) && !.dw_same_name(key, stem)) next
			rec <- .dw_read_record(path)
			out[[length(out) + 1L]] <- list(
				path = path, fetch_key = key, ext = tools::file_ext(name), current = current, there = there, rec = rec,
				stamp = if (current) .dw_fetch_stamp(rec, path) else sub(.DW_KEPT_RE, "\\2", name),
				fetched_at = .dw_record_time(rec), user = .dw_str1(rec$user), sha256 = tolower(.dw_str1(rec$sha256)))
		}
	}
	out
}

#' A fetch time as digits, and the start of a SHA-256 when one follows it
#'
#' The digits are the start of a stamp: `2026-12-29` gives `20261229`. Times
#' are UTC.
#' @keywords internal
#' @noRd
.dw_fetched_at_parts <- function(x) {
	if (inherits(x, "POSIXt")) x <- format(x, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
	else if (inherits(x, "Date")) x <- format(x)
	re <- "^([0-9]{4}-?[0-9]{2}-?[0-9]{2}([T ][0-9]{2}(:?[0-9]{2}(:?[0-9]{2})?)?)?)(Z|[+]00:?00)?(__([0-9a-f]{4,64}))?$"
	if (!is.character(x) || length(x) != 1L || is.na(x) || !grepl(re, x)) {
		stop(sprintf(
			"[cso_toolkit.dw_api_fetch] fetched_at = %s is not a fetch time.\n  Fix: write it as in the record, such as \"2026-12-29T05:31:00Z\", or its start, such as \"2026-12-29\". Times are UTC.",
			paste(format(x), collapse = ", ")), call. = FALSE)
	}
	list(digits = gsub("[^0-9]", "", sub(re, "\\1", x)), sha = sub(re, "\\7", x))
}

#' The SHA-256 that tells a copy from another of the same second
#'
#' The one its record gives (the old file's, for a converted copy), else the
#' file's.
#' @keywords internal
#' @noRd
.dw_version_sha <- function(x) {
	from <- if (is.list(x$rec$metadata)) x$rec$metadata$converted_from
	sha <- if (is.list(from)) .dw_str1(from$sha256) else NA_character_
	if (is.na(sha)) sha <- x$sha256
	if (is.na(sha) && x$there) sha <- .dw_sha256_file(x$path)
	if (is.na(sha)) "" else tolower(sha)
}

#' Is the file there, and the one its record describes?
#' @keywords internal
#' @noRd
.dw_version_intact <- function(x) {
	x$there && (is.na(x$sha256) || identical(tolower(.dw_sha256_file(x$path)), x$sha256) ||
	            x$sha256 %in% .dw_sha256_eol_variants(x$path))
}

#' The copies of one key that a session reads
#'
#' The sandbox's and the deposit's or, for a reviewer, the deposit's alone when
#' it has any.
#' @keywords internal
#' @noRd
.dw_fetch_all_versions <- function(api, fetch_key) {
	at <- function(p) .dw_fetch_versions(dirname(p), tools::file_path_sans_ext(basename(p)))
	here <- .dw_api_cache_path(api, fetch_key)
	deposit <- .dw_api_canonical_cache_path(api, fetch_key)
	repo <- .dw_fetch_at(here)$repo
	one <- identical(.normalize_for_comparison(here), .normalize_for_comparison(deposit))
	if (one && is.null(repo)) return(at(here))
	theirs <- at(deposit)
	if (.dw_reads_deposit("dw_api_fetch") && length(theirs)) return(theirs)
	every <- c(if (!is.null(repo)) at(repo), if (!one) at(here), theirs)
	# A staged file has no record, and its time is not a fetch time: it counts
	# only when no copy with a record has the same bytes.
	known <- vapply(every, function(x) x$sha256, "")
	Filter(function(x) !is.null(x$rec) || !x$there || !tolower(.dw_sha256_file(x$path)) %in% known, every)
}

#' Read the copy of a given fetch time, the current one or an earlier one
#'
#' Never calls the API.
#' @keywords internal
#' @noRd
.dw_fetch_earlier <- function(api, fetch_key, fetched_at, args, ignore = NULL, ext = NULL, v = TRUE, d = FALSE, fn = "dw_api_fetch") {
	asked <- .dw_fetched_at_parts(fetched_at)
	shown <- format(fetched_at)
	every <- Filter(function(x) is.null(ext) || identical(tolower(x$ext), ext), .dw_fetch_all_versions(api, fetch_key))
	stamps <- vapply(every, function(x) x$stamp, "")
	shas <- vapply(every, .dw_version_sha, "")
	ids <- if (length(every)) paste0(stamps, "__", shas) else character(0)
	hit <- startsWith(gsub("[^0-9]", "", stamps), asked$digits) & startsWith(shas, asked$sha)
	n <- length(unique(ids[hit]))
	if (n != 1L) {
		have <- sort(unique(ids))
		times <- sub("__.*$", "", have)
		listed <- vapply(have, function(id) {
			of <- which(ids == id)
			x <- every[[of[[1]]]]
			paste0("\n    ", sub("^(....)(..)(..)T(..)(..)(..)Z$", "\\1-\\2-\\3T\\4:\\5:\\6Z", x$stamp),
			       if (sum(times == x$stamp) > 1L) paste0("__", substr(sub("^.*__", "", id), 1L, 8L)),
			       if (!is.na(x$user)) paste0(" by ", x$user),
			       if (any(vapply(every[of], function(w) w$current, NA))) " (current)")
		}, "")
		stop(paste0(
			sprintf("[cso_toolkit.dw_api_fetch] %s/%s has %s fetched at %s.\n", api, fetch_key,
			        if (n) "more than one frozen copy" else "no frozen copy", shown),
			if (length(every)) paste0("  Copies:", paste(listed, collapse = ""),
			                          "\n  Fix: pass one of these times as fetched_at, as it is written here.")
			else "  There is no copy under this key.\n  Fix: check api and fetch_key."), call. = FALSE)
	}
	# The same fetch can be in two places, in an old format beside the open one,
	# or damaged in one of them: the first good file is read.
	found <- every[hit]
	x <- found[[order(!vapply(found, .dw_version_intact, NA), !vapply(found, function(x) x$there, NA),
	                  vapply(found, function(x) x$ext %in% c("pkl", "rds"), NA))[[1]]]]
	path <- x$path
	if (!x$there) {
		# A fetch that brought the same bytes as another: read that one's file.
		same <- Filter(function(w) !is.na(x$sha256) && identical(w$sha256, x$sha256) && .dw_version_intact(w), every)
		if (!length(same)) {
			.dw_stop("FILE_NOT_FOUND", sprintf(
				"[cso_toolkit.dw_api_fetch] The copy of %s/%s fetched at %s is not on file, only its record: %s.provenance.json\n  Fix: ask who keeps the deposit whether a file was removed from it.",
				api, fetch_key, shown, path), path = path)
		}
		path <- same[[1]]$path
	}
	if (identical(tools::file_ext(path), "pkl")) {
		.dw_stop("FORMAT_NOT_SUPPORTED", sprintf(
			"[cso_toolkit.dw_api_fetch] That copy of %s/%s is a .pkl, the format Python used before v0.21.0, and R cannot read it.\n  File: %s\n  Fix: read it in Python.",
			api, fetch_key, path), path = path)
	}
	.dw_msg(fn, api, "/", fetch_key, " the copy fetched at ", if (is.na(x$fetched_at)) x$stamp else x$fetched_at, ": ", path, v = v)
	exts <- .dw_fetch_exts(api, args)
	old_format <- identical(tools::file_ext(path), "rds")
	text <- .dw_fetch_is_text(api, if (old_format && length(exts) == 1L) exts else tolower(tools::file_ext(path)))
	# The file the session reads for that path, against the chosen record.
	.dw_fetch_check(api, fetch_key, .dw_fetch_resolved(path), args, ignore, text, earlier = x)
	.dw_fetch_deposited(api, fetch_key, .dw_fetch_resolved(path), earlier = TRUE)
	.dw_fetch_note(api, fetch_key, .dw_fetch_resolved(path), x$rec, earlier = TRUE, fn = fn)
	if (old_format) .dw_unlisted(dw_use(path, verbose = FALSE, debug = d)) else .dw_fetch_read(path, api, args, d)
}

#' Say when the copy read is not in the deposit (#607)
#'
#' A mirror write that failed, or a new file nobody deposited, leaves a session
#' computing from data that a reviewer does not get. Nothing is said when the
#' copy came from the deposit, or when the two raw data folders are one.
#' @param path The file read. @param earlier `TRUE` for one `fetched_at` chose:
#'   any of the deposit's copies will do.
#' @keywords internal
#' @noRd
.dw_fetch_deposited <- function(api, fetch_key, path, earlier = FALSE) {
	here <- dirname(.dw_api_cache_path(api, fetch_key))
	deposit <- .dw_api_canonical_cache_path(api, fetch_key, tools::file_ext(path))
	from <- dirname(path)
	if (basename(from) == .DW_KEPT_DIR) from <- dirname(from)
	norm <- .normalize_for_comparison
	if (identical(norm(here), norm(dirname(deposit))) || !identical(norm(from), norm(here))) return(invisible(TRUE))
	theirs <- .dw_fetch_versions(dirname(deposit), tools::file_path_sans_ext(basename(deposit)))
	theirs <- Filter(function(x) x$there && (earlier || x$current), theirs)
	mine <- tolower(c(.dw_sha256_file(path), .dw_sha256_eol_variants(path)))
	# The deposit can be on a slow network drive: its file is read only when its
	# record and its size do not settle it.
	same <- function(x) (x$sha256 %in% mine && identical(file.size(x$path), file.size(path))) ||
		tolower(.dw_sha256_file(x$path)) %in% mine
	if (any(vapply(theirs, same, NA))) return(invisible(TRUE))
	other <- if (length(theirs) && !earlier) theirs[[1]]
	.dw_warn("FETCH_NOT_DEPOSITED", "dw_api_fetch",
	         sprintf("The copy of %s/%s read here is not in the deposit: %s.", api, fetch_key,
	                 if (is.null(other)) "the deposit does not have it"
	                 else paste0("the deposit's is another one",
	                             if (!is.na(other$fetched_at)) paste0(", fetched at ", other$fetched_at),
	                             if (!is.na(other$user)) paste0(" by ", other$user))),
	         why = "a reviewer reads the deposit, so nobody else can get this result from the same data.",
	         fix = sprintf("put the file and its record in %s%s", dirname(deposit),
	                       if (is.null(other)) "." else ", with the folder _superseded; or, if the deposit's copy is the right one, delete the one in your raw data folder."),
	         path = path)
	invisible(FALSE)
}

#' The request, as the two fields of a record
#' @keywords internal
#' @noRd
.dw_request_fields <- function(request) {
	list(request = if (length(request)) lapply(request, function(v) if (length(v) == 1L) v else I(v))
	               else structure(list(), names = character(0)),
	     request_sha256 = .dw_request_sha256(request))
}

# ============================================================================
# How old a frozen fetch is (#603)
# ============================================================================
# A frozen fetch never expires. What the toolkit does is say how old it is: in
# dw_api_inventory(), in the list of the copies a run read, and, when the
# project sets a limit for a source, with a warning. dw_publish() makes the same
# two checks on the copies behind a file, and stops a publisher unless the call
# accepts them by name. The same in Python (dw_api.py) and Stata
# (_dw_fetch_age.ado); parity cases fetch_age and publish_fetch_age.

.dw_bad_setting <- function(fn, name, x, fix) {
	stop(sprintf("[cso_toolkit.%s] The setting %s is not a number of days: %s.\n  Fix: %s", fn, name,
	             paste(format(x), collapse = " "), fix), call. = FALSE)
}

#' The project's limit for the age of a source's copies, in days
#'
#' `dw_fetch_max_age` in the profile: a number for each source, by name
#' (`c(uis = 365, wb = 180)`), or one number for all.
#' @return Number, or `NA` when the project sets none for this source.
#' @keywords internal
#' @noRd
.dw_fetch_max_age <- function(api, fn) {
	x <- .try_get("dw_fetch_max_age")
	if (is.null(x) || !length(x) || (length(x) == 1L && is.null(names(x)) && is.atomic(x) && is.na(x))) return(NA_real_)
	fix <- "give days for each source by name, such as dw_fetch_max_age <- c(uis = 365, wb = 180), or one number for all."
	if (is.list(x) && all(lengths(x) == 1L)) x <- unlist(x)
	if (!is.numeric(x) || anyNA(x) || any(x < 0) || (is.null(names(x)) && length(x) > 1L)) .dw_bad_setting(fn, "dw_fetch_max_age", x, fix)
	if (is.null(names(x))) return(as.numeric(x))
	if (api %in% names(x)) as.numeric(x[[api]]) else NA_real_
}

#' How many days apart the copies of one source may be fetched
#'
#' `dw_fetch_max_spread` in the profile; 90 without it.
#' @keywords internal
#' @noRd
.dw_fetch_max_spread <- function(fn) {
	x <- .try_get("dw_fetch_max_spread")
	if (is.null(x) || (length(x) == 1L && is.atomic(x) && is.na(x))) return(90)
	if (!is.numeric(x) || length(x) != 1L || x < 0) .dw_bad_setting(fn, "dw_fetch_max_spread", x, "give one number of days, such as dw_fetch_max_spread <- 90.")
	as.numeric(x)
}

#' The copies of one source that were fetched furthest apart
#' @param f A list of fetches with `fetch_key` and `fetched_at`.
#' @return `NULL` with fewer than two known times, else `days` and `text`.
#' @keywords internal
#' @noRd
.dw_fetch_spread <- function(f) {
	at <- lapply(f, function(x) .dw_parse_iso(.dw_str1(x$fetched_at)))
	f <- f[!vapply(at, is.na, NA)]
	at <- vapply(at[!vapply(at, is.na, NA)], as.numeric, 0)
	if (length(at) < 2L) return(NULL)
	a <- which.min(at); b <- which.max(at)
	say <- function(i) sprintf("%s on %s", f[[i]]$fetch_key, format(as.POSIXct(at[[i]], origin = "1970-01-01", tz = "UTC"), "%Y-%m-%d", tz = "UTC"))
	list(days = as.integer(floor((at[[b]] - at[[a]]) / 86400)), text = sprintf("%s, %s", say(a), say(b)))
}

#' Say how old the copy is that was just read, and list it for the run
#'
#' `FETCH_OLD` when it is older than the project's limit for its source. Inside
#' a run that keeps records the copy is added to `fetches.jsonl`, and
#' `FETCH_DATES_MIXED` says when the source's copies in that file were fetched
#' far apart. A copy that `fetched_at` chose is listed and not warned about: the
#' call asked for that one.
#' @keywords internal
#' @noRd
.dw_fetch_note <- function(api, fetch_key, path, rec, earlier = FALSE, status = "frozen", fn = "dw_api_fetch") {
	at <- .dw_record_time(rec)
	age <- .dw_age_days(at)
	limit <- .dw_fetch_max_age(api, "dw_api_fetch")
	spread <- .dw_fetch_max_spread("dw_api_fetch")
	if (!earlier && !is.na(age) && !is.na(limit) && age > limit) {
		.dw_warn("FETCH_OLD", "dw_api_fetch",
		         sprintf("The frozen copy of %s/%s is %d days old, and the project's limit for %s is %s.", api, fetch_key, age, api, format(limit, digits = 15, scientific = FALSE)),
		         why = "a frozen fetch never expires, so nothing else says that the source may have moved on.",
		         fix = "nothing, if this is the data the result should be made from; or, as the producer, fetch it again with overwrite = TRUE.",
		         path = path)
	}
	listed <- .dw_run_fetch(fn, path, status, api, fetch_key, rec = rec, chosen = earlier)
	if (is.null(listed) || listed$seen || earlier) return(invisible(age))
	same <- Filter(function(x) identical(x$api, api) && !isTRUE(x$chosen), listed$before)
	was <- .dw_fetch_spread(same)
	now <- .dw_fetch_spread(c(same, list(listed$mine)))
	if (!is.null(now) && now$days > spread && (is.null(was) || was$days <= spread)) {
		.dw_warn("FETCH_DATES_MIXED", "dw_api_fetch",
		         sprintf("The copies of %s this run has read were fetched %d days apart: %s.", api, now$days, now$text),
		         why = "a source changes between two fetches, so the copies may not agree with each other.",
		         fix = "check whether the source had a release in between; if it did, the producer fetches the older ones again with overwrite = TRUE.")
	}
	invisible(age)
}

#' The frozen fetches among the inputs that a file's record names
#'
#' An input is a frozen fetch when the deposit's `_apis/` has a copy of that
#' file name with the same SHA-256: the current one or one an overwrite
#' replaced, in a source's folder or, for a key with a slash in it, in a folder
#' below it. An input whose path says `_apis/` and that the deposit does not
#' have is listed too, with no time.
#' @param rec The file's record.
#' @return A list: `state` is `"no inputs"`, `"checked"`, `"unknown"` (the
#'   project has no raw data folder in the deposit) or `"unreachable"` (it has
#'   one, or an input is a fetch, and the folder is not there); `fetches` has
#'   one entry per fetch: `api`, `fetch_key`, `fetched_at`, `age_days`.
#' @keywords internal
#' @noRd
.dw_fetch_behind <- function(rec) {
	found <- function(state, fetches = list()) list(state = state, fetches = fetches)
	inputs <- if (is.list(rec$metadata)) rec$metadata$inputs
	if (!is.list(inputs) || !length(inputs)) return(found("no inputs"))
	inputs <- Filter(function(i) is.list(i) && !is.na(.dw_str1(i$file)), inputs)
	files <- vapply(inputs, function(i) gsub("\\", "/", .dw_str1(i$file), fixed = TRUE), "")
	is_fetch <- grepl("(^|/)_apis/[^/]+/.", files)
	root <- .dw_str1(.try_get("teamsRawDataCanonical"))
	base <- file.path(root, "_apis")
	if (is.na(root) || !dir.exists(base)) {
		if (any(is_fetch) || (!is.na(root) && !dir.exists(root))) return(found("unreachable"))
		return(found(if (is.na(root)) "unknown" else "checked"))
	}
	folders <- setdiff(list.dirs(base, recursive = TRUE, full.names = FALSE), "")
	folders <- sort(folders[!grepl(sprintf("(^|/)([.]|%s(/|$))", .DW_KEPT_DIR), folders)], method = "radix")
	entry <- function(folder, key, at) {
		parts <- strsplit(folder, "/", fixed = TRUE)[[1]]
		list(api = parts[[1]], fetch_key = paste(c(parts[-1], key), collapse = "/"), fetched_at = at, age_days = .dw_age_days(at))
	}
	stem_of <- function(name) if (grepl(.DW_KEPT_RE, name)) sub(.DW_KEPT_RE, "\\1", name) else tools::file_path_sans_ext(name)
	out <- list()
	for (n in seq_along(inputs)) {
		stem <- stem_of(basename(files[[n]]))
		sha <- tolower(.dw_str1(inputs[[n]]$sha256))
		there <- FALSE
		if (!is.na(sha)) for (a in folders) {
			hit <- Filter(function(x) identical(if (is.na(x$sha256) && x$there) tolower(.dw_sha256_file(x$path)) else x$sha256, sha),
			              .dw_fetch_versions(file.path(base, a), stem))
			if (!length(hit)) next
			there <- TRUE
			# The same bytes can have been fetched more than once: the last time counts.
			x <- hit[[order(vapply(hit, function(h) h$stamp, ""), decreasing = TRUE, method = "radix")[[1]]]]
			out[[length(out) + 1L]] <- entry(a, x$fetch_key, x$fetched_at)
		}
		if (!there && is_fetch[[n]]) {
			at <- sub(sprintf("/%s$", .DW_KEPT_DIR), "", dirname(sub("^(.*/)?_apis/", "", files[[n]])))
			out[[length(out) + 1L]] <- entry(at, stem, NA_character_)
		}
	}
	found("checked", unique(out))
}

# ============================================================================
# A source of the caller's own (#608)
# ============================================================================

#' Check `fetch` and `request`, and give the request as arguments
#' @param dots The names of the other arguments of the call.
#' @keywords internal
#' @noRd
.dw_own_source <- function(api, fetch, request, dots) {
	halt <- function(...) stop(sprintf(paste0("[cso_toolkit.dw_api_fetch] ", ...)), call. = FALSE)
	if (!is.character(api) || length(api) != 1L || is.na(api) || !grepl("^[A-Za-z][A-Za-z0-9_-]*$", api)) {
		halt("api names your source, and the folder of its copies: letters, digits, - and _, with a letter first.\n  Fix: give it a short name, such as api = \"my_source\".")
	}
	# Windows does not look at the letter case of a folder.
	if (tolower(api) %in% names(.dw_fetch_args)) {
		api <- tolower(api)
		stop(sprintf(paste0("[cso_toolkit.dw_api_fetch] %s is a source the toolkit fetches itself, so fetch and request do not go with it.\n",
		                    "  Why: a copy under %s must be what that source sent.\n  Fix: give your source another name as api, or drop fetch and request."), api, api), call. = FALSE)
	}
	if (!is.null(fetch) && !is.function(fetch)) {
		halt("fetch must be a function without arguments that returns the data.\n  Fix: fetch = function() my_download(year = 2025).")
	}
	if (length(dots)) {
		stop(sprintf("[cso_toolkit.dw_api_fetch] Not an argument of a source of your own: %s.\n  Why: what the call asks for goes in request, and fetch is called without arguments.\n  Fix: request = list(%s = ...).",
		             paste(dots, collapse = ", "), dots[[1]]), call. = FALSE)
	}
	if (is.null(request)) return(list())
	if (!(is.list(request) || is.atomic(request)) || is.object(request) || (length(request) && (is.null(names(request)) || any(!nzchar(names(request)))))) {
		halt("request must be a list in which every entry has a name.\n  Fix: request = list(year = 2025).")
	}
	twice <- unique(names(request)[duplicated(names(request))])
	if (length(twice)) {
		stop(sprintf("[cso_toolkit.dw_api_fetch] request has more than one entry with the name %s.\n  Fix: give the values together, such as request = list(%s = c(\"A\", \"B\")).",
		             paste(twice, collapse = ", "), twice[[1]]), call. = FALSE)
	}
	.dw_redact_query(as.list(request))
}

#' A request without the credentials in its texts
#'
#' A text such as `"year=2025&api_key=..."` is read as the query of a URL. A
#' value whose own name is a credential is left out later, as in any request.
#' @keywords internal
#' @noRd
.dw_redact_query <- function(x) {
	if (is.list(x) && !is.object(x)) {
		x[] <- lapply(x, .dw_redact_query)
		return(x)
	}
	if (!is.character(x) || is.object(x)) return(x)
	i <- which(!is.na(x) & grepl("=", x, fixed = TRUE) & !grepl("^[A-Za-z][A-Za-z0-9+.-]*://", x))
	x[i] <- vapply(x[i], function(s) {
		mark <- if (startsWith(s, "?")) "" else "?"
		substring(.dw_redact_url(paste0("q://", mark, s)), 5L + nchar(mark))
	}, "", USE.NAMES = FALSE)
	x
}

#' Call the caller's own function for the data
#' @keywords internal
#' @noRd
.dw_own_fetch <- function(fetch, api) {
	x <- fetch()
	if (!is.data.frame(x)) {
		stop(sprintf("[cso_toolkit.dw_api_fetch] The function in fetch gave an object of class %s for %s, not a table, so nothing was frozen.\n  Why: a copy is kept as a table that R, Python and Stata read.\n  Fix: return a data frame.",
		             class(x)[[1]], api), call. = FALSE)
	}
	if (!length(x)) {
		stop(sprintf("[cso_toolkit.dw_api_fetch] The function in fetch gave a table without columns for %s, so nothing was frozen.\n  Fix: return the data; when the source has none, stop with a message.", api), call. = FALSE)
	}
	x
}

# ============================================================================
# dw_api_fetch — main entry point
# ============================================================================

# The metadata keys dw_api_fetch() sets itself; a caller's metadata= cannot
# replace them (step 4, decision 4, docs/qa-audit-2026-12-05/decisions.md).
# `cache_key` is the name of `fetch_key` in a record written before v0.21.0.
.dw_api_reserved_keys <- c("api", "fetch_key", "cache_key", "fetched_at", "elapsed_secs",
                           "refresh_flag", "fetch_args", "request", "request_sha256",
                           "previous_fetch", "converted_from", "converted_at")

#' The caller's metadata= without the keys the toolkit sets, with a warning
#' naming any that were dropped
#' @keywords internal
#' @noRd
.dw_api_caller_metadata <- function(metadata) {
	if (is.null(metadata) || !length(metadata)) return(NULL)
	# An entry without a name has no key to record under: it was dropped
	# without a word (#320). Python warns the same way.
	nm <- names(metadata)
	unnamed <- if (is.null(nm)) rep(TRUE, length(metadata)) else is.na(nm) | nm == ""
	if (any(unnamed)) {
		.dw_warn("FETCH_METADATA_UNNAMED", "dw_api_fetch",
			message = sprintf("metadata= has %d entr%s without a name; the copy's provenance leaves %s out.",
				sum(unnamed), if (sum(unnamed) > 1) "ies" else "y", if (sum(unnamed) > 1) "them" else "it"),
			why = "the record keeps each entry under its name.",
			fix = "name every entry, e.g. metadata = list(note = \"...\").")
		metadata <- metadata[!unnamed]
		if (!length(metadata)) return(NULL)
	}
	clash <- intersect(names(metadata), .dw_api_reserved_keys)
	if (length(clash)) {
		.dw_warn("FETCH_METADATA_RESERVED", "dw_api_fetch",
			message = sprintf("metadata key(s) %s are set by the toolkit; the copy's provenance keeps the toolkit's value%s.",
				paste(clash, collapse = ", "), if (length(clash) > 1) "s" else ""),
			why = "the toolkit records the fetch under these names.",
			fix = sprintf("rename your key(s), e.g. my_%s.", clash[[1]]))
	}
	metadata[!names(metadata) %in% .dw_api_reserved_keys]
}

#' Fetch from an external API once, and read the frozen copy from then on
#'
#' An API returns today's data. `dw_api_fetch()` keeps the answer a result was
#' made from: a **frozen fetch**, a dated file in the deposit with a record of
#' the request, who made it, when, and the file's SHA-256. It never expires.
#'
#' What the call may do follows from the session's mode:
#' \itemize{
#'   \item **A copy exists**: it is read, in any mode.
#'   \item **No copy, producer**: the API is called, the answer is frozen with
#'         [dw_save()], and the frozen copy is read back and returned, so the
#'         first run and every later run compute from the same object.
#'   \item **No copy, reviewer**: stops. A live call needs `dw_mode` to be
#'         `producer` and `dw_apis_allowed` to be `TRUE`.
#'   \item **`overwrite = TRUE`**: a producer calls the API and replaces the
#'         copy; a reviewer's session stops. The copy it replaces is kept, with
#'         its record, in the folder `_superseded` beside it, in the deposit
#'         too, and the toolkit never deletes it. When the answer is the same
#'         as before, only the record is kept.
#'   \item **`fetched_at =`**: the copy of that fetch time is read, the current
#'         one or an earlier one, in any mode. The API is never called. A
#'         reviewer's session reads the deposit's copies when it has any.
#' }
#'
#' @section What is checked on every read:
#' \itemize{
#'   \item The copy must be the file its record describes. When the SHA-256
#'         differs the call stops with the code `FETCH_COPY_CHANGED`.
#'   \item The copy must answer this request. The arguments of the call are
#'         compared with the request in the record, and when they differ the
#'         call stops with `FETCH_REQUEST_DIFFERS` and names them. Give a new
#'         request a new `fetch_key`. A call without request arguments has
#'         nothing to compare and reads the copy. Credentials are never
#'         recorded, so they are never compared.
#'   \item A copy with no record is read, with the warning `FETCH_NO_RECORD`.
#' }
#' See [dw_warnings()] for the codes.
#'
#' @section How old a copy is:
#' A copy never expires, and [dw_api_inventory()] gives its age in days. Two
#' settings of the project profile, also used by [dw_publish()]:
#' \itemize{
#'   \item `dw_fetch_max_age`: days for each source, such as
#'         `c(uis = 365, wb = 180)`, or one number for all. A read of an older
#'         copy gives `FETCH_OLD`: a warning for a producer, a note for a
#'         reviewer. Not set, nothing is said.
#'   \item `dw_fetch_max_spread`: in a run of [dw_run()] that keeps records,
#'         `FETCH_DATES_MIXED` says when the copies of one source that the run
#'         read were fetched more than this many days apart. 90 when not set.
#' }
#' Such a run lists every copy it read or fetched in `fetches.jsonl`, in its folder.
#'
#' @section Formats:
#' A copy is in a format R, Python and Stata share. A table is a `.csv` (or
#' `.tsv`, for a `github_raw` file that is one). `json_get` keeps the JSON text
#' as it was sent, in a `.json`, and `http` the body, in a `.txt`; so does
#' `github_raw` for any other file. Read these with `dw_api_fetch()` or
#' [dw_use_fetch()], not with [dw_use()], which takes a `.txt` for a table.
#'
#' A copy from before v0.21.0 can be an `.rds`, which only R reads. A
#' producer's first read also writes it in the open format, with its original
#' fetch time, and keeps the old file (`FETCH_OLD_FORMAT`). An `.rds` of JSON
#' with a single value in a list stays as it is: it does not say whether the
#' source sent the value or a list of one.
#'
#' Layout: `teamsRawData/_apis/<api>/<fetch_key>.<ext>` with a sibling
#' `.provenance.json`. An earlier copy is
#' `_superseded/<fetch_key>__<fetch time>__<start of its SHA-256>.<ext>` in the
#' same folder, and the record of the copy that replaced it names it
#' (`metadata$previous_fetch`: sha256, user, fetched_at, kept_as).
#'
#' @section Places (from v0.23.0):
#' In a project whose `cso_project.yml` sets `places`, a producer's copy is
#' kept as [dw_save()] keeps a file: in the repository, on Teams and on Z:,
#' with one record. A read follows the rule of [dw_use()]: a newer copy in the
#' deposit is brought to the repository first (`USE_COPY_UPDATED`), and one
#' that Teams lacks is read where it is (`USE_LOCAL_COPY`). An overwrite stops,
#' before the API is called, when a colleague's copy was never read here
#' (`FILE_DIFFERS`; `takeover = TRUE` replaces it).
#'
#' @param api Character. API identifier. One of `"uis"`, `"sdmx"`,
#'   `"sdmx_codelist"`, `"wb"`, `"ilo"`, `"unsd_sdg"`, `"github_raw"`,
#'   `"http"`, `"json_get"`, `"csv"`. See file header for details.
#'   `"wb_indicators"` was removed in v0.21.0 and stops with a message. With
#'   `fetch`, a name of your own for the source.
#' @param fetch_key Character. Short snake_case identifier used as the
#'   file's basename. One key stands for one request.
#' @param overwrite Logical. If `TRUE`, call the API even when a copy exists
#'   and replace that copy (producer only). Default `FALSE`: an existing
#'   copy is read and never replaced.
#' @param ext Character. File extension of the copy. Default `NULL`: the
#'   source's own format (see Formats). `"rds"` is refused.
#' @param ignore_args Character. Names of request arguments to leave out of
#'   the comparison with the record, for a value that changes from run to run,
#'   such as `ignore_args = "end_date"`. A default the fetcher works out from
#'   today's date never needs this.
#' @param fetched_at Read the copy fetched at this time (UTC): text as in the
#'   record, such as `"2026-12-29T05:31:00Z"`, or the start of it that names
#'   one copy, such as `"2026-12-29"`; or a `Date` or `POSIXct`. Two copies of
#'   the same second are told apart by the start of their SHA-256, after two
#'   underscores: `"2026-12-29T05:31:00Z__4a7f58ea"`.
#'   `dw_api_inventory(history = TRUE)` lists the times.
#' @param fetch A function without arguments that returns a data frame, for a
#'   source the toolkit does not know. It is called only where a live call is
#'   allowed: in a producer's session that has no frozen copy, or with
#'   `overwrite = TRUE`. The copy then follows the same rules as any other.
#' @param request Named list: what `fetch` asks for, such as
#'   `list(year = 2025)`. The toolkit cannot read it out of the function; it is
#'   kept in the record, and a later call with another request stops with
#'   `FETCH_REQUEST_DIFFERS`. Without it nothing is compared.
#' @param metadata Named list merged into the copy's
#'   `.provenance.json` sidecar. A key the toolkit sets itself (`api`,
#'   `fetch_key`, `cache_key`, `fetched_at`, `elapsed_secs`, `refresh_flag`, `fetch_args`,
#'   `request`, `request_sha256`, `previous_fetch`, `converted_from`,
#'   `converted_at`) keeps the toolkit's value, with a warning.
#' @param takeover Logical. Multi-producer projects only: forwarded to
#'   [dw_save()] to replace a copy that was changed outside `dw_save()` or
#'   fetched by another user after this session started. Default `FALSE`.
#'   In a multi-producer project a copy fetched by another user is only
#'   ever replaced through `overwrite = TRUE`.
#' @param ... API-specific arguments - see the per-API helpers
#'   (`.api_fetch_uis`, `.api_fetch_sdmx`, etc.). Each must be named. Only
#'   `api` and `fetch_key` are read by position: `overwrite`, `ext`,
#'   `metadata`, `takeover`, `verbose` and `debug` come after `...`, so R
#'   takes them only when they are named in full. Before v0.20.1 they came
#'   before `...`, and R took an argument that abbreviated one of them for
#'   it: `ref = "<sha>"` was read as `refresh` (now `overwrite`), never reached the
#'   `github_raw` fetcher, and the default branch was fetched (#606).
#'   `cache_key` and `refresh`, the names of `fetch_key` and `overwrite`
#'   before v0.21.0, stop with a message.
#'
#' @return The content of the frozen copy: a tibble for a table, a string for
#'   `http`, the parsed object for JSON, and one element per line for any
#'   other `github_raw` file.
#'
#' @examples
#' # A frozen copy is read without the network; here it is written by hand
#' # in a temporary root, so it has no record and the call says so
#' root <- tempfile("apis_")
#' dir.create(file.path(root, "_apis", "wb"), recursive = TRUE)
#' write.csv(data.frame(iso3c = "BFA", date = 2022, value = 22e6),
#'           file.path(root, "_apis", "wb", "wb_population.csv"), row.names = FALSE)
#' teamsRawData <- root; teamsRawDataCanonical <- root; dw_apis_allowed <- FALSE
#' suppressWarnings(dw_api_fetch(api = "wb", fetch_key = "wb_population", verbose = FALSE))
#' rm(teamsRawData, teamsRawDataCanonical, dw_apis_allowed)
#'
#' \dontrun{
#' # A first fetch needs a producer's session (network)
#' entrance_age_primary <- dw_api_fetch(
#'   api      = "uis",
#'   endpoint = "indicators",
#'   params   = list(indicator = "299905"),
#'   fetch_key = "uis_entrance_age_primary"
#' )
#'
#' # A source of your own: the function is called only for a first fetch or
#' # with overwrite = TRUE
#' dw_api_fetch(
#'   api       = "my_source",
#'   fetch_key = "births_2025",
#'   fetch     = function() read.csv("https://example.org/births.csv?year=2025"),
#'   request   = list(year = 2025)
#' )
#' }
#' @seealso [dw_api_inventory()] to list the frozen fetches; [dw_warnings()] for the codes;
#'   [dw_save()] (used to write a copy) and [dw_use()] (used to read a table back).
#' @family api
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#' @export
dw_api_fetch <- function(api,
                         fetch_key,
                         ...,
                         overwrite = FALSE,
                         ext = NULL,
                         ignore_args = NULL,
                         fetched_at = NULL,
                         fetch = NULL,
                         request = NULL,
                         metadata = NULL,
                         takeover = FALSE,
                         verbose = NULL,
                         debug = NULL) {

	# `...` comes straight after `fetch_key` (#606), so anything unnamed in
	# it was meant for `overwrite` or another optional argument by position
	# and would otherwise travel to the fetcher.
	.dw_dots_named("dw_api_fetch", substitute(list(...)), "overwrite = TRUE")
	args <- list(...)
	renamed <- c(cache_key = "fetch_key", refresh = "overwrite")
	.dw_args_renamed("dw_api_fetch", renamed, names(renamed) %in% names(args))
	.dw_reviewer_no_overwrite("dw_api_fetch", "a frozen fetch", overwrite)

	if (identical(api, "wb_indicators")) .dw_wb_indicators_removed(fetch_key)
	own <- !is.null(fetch) || !is.null(request)
	if (own) args <- .dw_own_source(api, fetch, request, names(args))
	.dw_check_ignore_args(ignore_args, api, args, own)

	exts <- .dw_fetch_ext(api, ext, args)
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	.dw_dbg("dw_api_fetch", "api=", api, " fetch_key=", fetch_key, " overwrite=", overwrite, " ext=", paste(exts, collapse = "|"), d = d)
	.dw_check_fetch_options(api, exts, args)
	if (!is.null(fetched_at)) {
		if (isTRUE(overwrite)) {
			stop("[cso_toolkit.dw_api_fetch] fetched_at and overwrite do not go together.\n  Why: fetched_at reads a copy that is on file; overwrite brings today's data.\n  Fix: drop one of them.", call. = FALSE)
		}
		return(.dw_fetch_earlier(api, fetch_key, fetched_at, args, ignore_args, if (!is.null(ext)) exts, v, d))
	}
	found <- .dw_fetch_hits(api, fetch_key, ext, exts, args, overwrite)
	hit <- found$hit; hit_old <- found$old
	if (!isTRUE(overwrite)) {
		read <- .dw_fetch_saved(api, fetch_key, found, exts, args, ignore_args, v, d)
		if (!is.null(read)) return(read$x)
	}

	# No copy (or `overwrite`): only a producer may call the API.
	if (length(exts) > 1L) exts <- "csv"   # github_raw without a path: its fetcher stops
	cache_path           <- .dw_api_cache_path(api, fetch_key, exts)
	canonical_cache_path <- .dw_api_canonical_cache_path(api, fetch_key, exts)
	refusal <- .dw_live_refusal()
	at <- .dw_fetch_at(cache_path)
	if (!is.null(refusal)) {
		cached <- !is.na(hit) || !is.na(hit_old)
		.dw_require_no_api(
			api_name = sprintf("dw_api_fetch('%s', fetch_key='%s')", api, fetch_key),
			reason = if (isTRUE(overwrite) && cached)
				sprintf("overwrite requested; the frozen copy at %s is read without it", if (is.na(hit)) hit_old else hit)
			else sprintf("no frozen copy at %s", canonical_cache_path),
			why = refusal
		)
	}

	# What can refuse the overwrite does so before the API is called: the
	# guards of a multi-producer project, and a folder that cannot be written.
	if (!is.null(at)) .dw_save_at(cache_path, takeover = takeover)
	if (isTRUE(overwrite)) {
		if (file.exists(cache_path)) .dw_collab_preflight(cache_path, takeover = takeover, based = !is.null(at), v = v, d = d)
		for (p in .dw_fetch_places(cache_path, canonical_cache_path)) .dw_keep_folder(p)
	}

	# Producer mode: dispatch on api
	.dw_msg("dw_api_fetch", api, "/", fetch_key, " fetching live...", v = v)
	t0 <- Sys.time()
	result <- if (!is.null(fetch)) .dw_own_fetch(fetch, api) else switch(api,
		"uis"            = do.call(.api_fetch_uis,            args),
		"sdmx"           = do.call(.api_fetch_sdmx,           args),
		"sdmx_codelist"  = do.call(.api_fetch_sdmx_codelist,  args),
		"wb"             = do.call(.api_fetch_wb,             args),
		"ilo"            = do.call(.api_fetch_ilo,            args),
		"unsd_sdg"       = do.call(.api_fetch_unsd_sdg,       args),
		"github_raw"     = do.call(.api_fetch_github_raw,     args),
		"http"           = do.call(.api_fetch_http,           args),
		"json_get"       = do.call(.api_fetch_json_get,       args),
		"csv"            = do.call(.api_fetch_csv,            args),
		stop(sprintf(
			"[cso_toolkit.dw_api_fetch] Unsupported api '%s'.\n  Supported: uis, sdmx, sdmx_codelist, wb, ilo, unsd_sdg, github_raw, http, json_get, csv\n  Fix: pass one of the supported strings as `api =`; for another source, pass a function that returns its data as `fetch =`.",
			api
		), call. = FALSE)
	)
	result <- .dw_cells_settled(result, fetch_key, tolower(tools::file_ext(cache_path)))
	elapsed <- as.numeric(difftime(Sys.time(), t0, units = "secs"))
	.dw_dbg("dw_api_fetch", "fetched in ", round(elapsed, 2), "s; rows=", if (is.data.frame(result)) nrow(result) else NA, d = d)

	# `overwrite = TRUE` over an existing copy is the explicit confirmation to
	# replace it: pass overwrite + force so dw_save()'s producer overwrite gate
	# (overwrite = NULL -> FALSE in producer mode) does not refuse the
	# documented replacement. Without it an existing copy is read (above)
	# and is never replaced.
	# The copy can be in the deposit only, and dw_save() asks there too.
	# Each copy that is about to be replaced is kept first, where it is (#601),
	# and the new record names the deposit's (`previous_fetch`). dw_save()'s
	# guards for multi-producer projects still apply (`takeover`).
	kept <- if (isTRUE(overwrite)) lapply(.dw_fetch_places(cache_path, canonical_cache_path), .dw_keep_copy)
	replacing <- length(kept) > 0L
	previous <- NULL
	if (replacing) {
		previous <- c(kept[[1]][c("sha256", "user", "fetched_at")],
		              list(kept_as = paste0(.DW_KEPT_DIR, "/", basename(kept[[1]]$kept))))
	} else if (isTRUE(overwrite)) {
		# A copy of before v0.21.0 is not replaced: it stays where it is.
		old <- if (is.na(hit_old)) .dw_fetch_find(api, fetch_key, "pkl") else hit_old
		if (!is.na(old)) {
			old <- .dw_fetch_there(old)
			rec <- .dw_read_record(old)
			previous <- list(sha256 = .dw_sha256_file(old), user = .dw_str1(rec$user),
			                 fetched_at = .dw_record_time(rec), kept_as = basename(old))
		}
	}

	# Freeze it (writes via dw_save -> mode-aware path + Z: mirror +
	# provenance sidecar).
	api_metadata <- c(
		list(
			api           = api,
			fetch_key     = fetch_key,
			fetched_at    = .dw_now_iso(),
			elapsed_secs  = elapsed,
			refresh_flag  = isTRUE(overwrite),
			# Credentials passed to the fetcher (token, headers, api_key, ...)
			# never reach the sidecar, as in Python.
			fetch_args    = .dw_redact_sensitive(args)
		),
		.dw_request_fields(.dw_fetch_request(api, args, .dw_fetch_is_text(api, exts))),
		if (!is.null(previous)) list(previous_fetch = previous)
	)
	api_metadata <- c(api_metadata, .dw_api_caller_metadata(metadata))
	dw_save(result, path = cache_path, metadata = api_metadata,
	        overwrite = if (replacing) TRUE else NULL, force = replacing,
	        takeover = takeover, verbose = v, debug = d)
	if (!is.null(at)) cache_path <- switch(at$home, repo = at$repo, teams = at$teams, z = at$z)

	.dw_same_answer(kept)
	if (!is.null(previous)) {
		same <- identical(tolower(.dw_sha256_file(cache_path)), tolower(previous$sha256))
		# Without a record of the earlier fetch, the copy itself was kept.
		only_record <- same && length(kept) && !file.exists(kept[[1]]$kept)
		others <- Filter(function(k) !identical(k$sha256, tolower(previous$sha256)), kept)
		.dw_warn("FETCH_REPLACED", "dw_api_fetch",
		         sprintf("%s/%s was fetched again, and replaces the copy fetched%s%s; %s%s", api, fetch_key,
		                 if (is.na(previous$fetched_at)) "" else paste0(" at ", previous$fetched_at),
		                 if (is.na(previous$user)) "" else paste0(" by ", previous$user),
		                 if (same) "the data are the same, byte for byte." else "the data differ.",
		                 paste(vapply(others, function(k) sprintf(" The copy in %s was another one; it is kept there too.",
		                                                          dirname(k$path)), ""), collapse = "")),
		         why = "overwrite asks the API again, and what it answers can change from one day to the next.",
		         fix = if (only_record) "nothing; the record of the earlier fetch is kept."
		               else sprintf("nothing, if you meant to bring today's data. The earlier copy is kept as %s; fetched_at reads it.", previous$kept_as),
		         path = cache_path)
	} else {
		.dw_warn("FETCH_NEW", "dw_api_fetch",
		         sprintf("%s/%s had no frozen copy, so the API was called and the answer frozen.", api, fetch_key),
		         why = "a new source, a new key and a mistyped key all look the same here.",
		         fix = "nothing, if the key is new; if not, correct fetch_key and delete the new copy.",
		         path = cache_path)
	}
	.dw_fetch_deposited(api, fetch_key, cache_path)
	.dw_fetch_note(api, fetch_key, cache_path, .dw_read_record(cache_path), status = "fetched")
	# The copy, not the answer: the first run and every later one compute from
	# the same object (#607).
	result <- .dw_fetch_read(cache_path, api, args, d)
	.dw_msg("dw_api_fetch", "done: ", api, "/", fetch_key, " (", if (is.data.frame(result)) paste0(nrow(result), " rows") else class(result)[1], ")", v = v)
	result
}

#' Find the frozen copy of a call, in the open format or in R's old one
#' @return List: `hit` and `old`, each a path or `NA`.
#' @keywords internal
#' @noRd
.dw_fetch_hits <- function(api, fetch_key, ext, exts, args, overwrite = FALSE) {
	hit <- .dw_fetch_find(api, fetch_key, exts)
	if (is.na(hit) && identical(api, "github_raw") && is.null(ext) && length(exts) == 1L) {
		# The key of a file of another type is taken: the check of the request
		# then stops, as it does for another path of the same type.
		hit <- .dw_fetch_find(api, fetch_key, setdiff(.dw_fetch_exts(api), exts))
		if (!is.na(hit) && isTRUE(overwrite)) {
			stop(sprintf(
				"[cso_toolkit.dw_api_fetch] %s/%s is frozen as .%s, and this call asks for a .%s.\n  Why: one key stands for one request, so the new file cannot replace the old one.\n  Fix: give the new request a new fetch_key.",
				api, fetch_key, tools::file_ext(hit), exts), call. = FALSE)
		}
	}
	list(hit = hit, old = if (is.na(hit)) .dw_fetch_find(api, fetch_key, "rds") else NA_character_)
}

#' Check the frozen copy against the call, and read it. Never calls the API
#' @param found From [.dw_fetch_hits()].
#' @return `NULL` when there is no copy; else a list with the content, `x`.
#' @keywords internal
#' @noRd
.dw_fetch_saved <- function(api, fetch_key, found, exts, args, ignore = NULL, v = TRUE, d = FALSE, fn = "dw_api_fetch") {
	if (!is.na(found$hit)) {
		hit <- .dw_fetch_here(found$hit, v)
		.dw_msg(fn, api, "/", fetch_key, " frozen copy: ", hit, v = v)
		text <- .dw_fetch_is_text(api, tolower(tools::file_ext(hit)))
		file <- .dw_fetch_resolved(hit)
		rec <- .dw_fetch_check(api, fetch_key, file, args, ignore, text)
		.dw_fetch_deposited(api, fetch_key, file)
		.dw_fetch_note(api, fetch_key, file, rec, fn = fn)
		return(list(x = .dw_fetch_read(hit, api, args, d)))
	}
	if (!is.na(found$old)) return(list(x = .dw_fetch_old(found$old, api, fetch_key, exts, args, ignore, d, convert = fn == "dw_api_fetch", fn = fn)))
	python <- .dw_fetch_find(api, fetch_key, "pkl")
	if (!is.na(python)) {
		.dw_stop("FORMAT_NOT_SUPPORTED", sprintf(
			"[cso_toolkit.%s] The frozen copy of %s/%s is a .pkl, the format Python used before v0.21.0, and R cannot read it.\n  File: %s\n  Fix: call dw_api_fetch() for it once in Python, in a producer's session. That writes the copy in an open format, with its original fetch time.",
			fn, api, fetch_key, python), path = python)
	}
	NULL
}

#' Read a saved fetch, and never call the API
#'
#' For the step of a pipeline that uses a fetch, when another step made it.
#' `dw_use_fetch()` finds the copy, checks it and reads it exactly as
#' [dw_api_fetch()] does, with the same warnings. When there is no copy it
#' stops, in a producer's session too, and names the script that fetches.
#'
#' Repeat the arguments of the fetch (`indicator`, `url` and so on), and the
#' call checks that the copy answers that request. Without them nothing is
#' compared. A table comes back as a data frame, JSON as the parsed object and
#' `http` as text. [dw_use()] on the same file would return a `.json` or a
#' `.txt` in another form: this is the way to read those copies.
#'
#' An `.rds` from before v0.21.0 is read as it is (`FETCH_OLD_FORMAT`), and
#' never converted; [dw_api_fetch()] does that. In a run that keeps
#' records the read is listed in `fetches.jsonl`, as a read of `dw_api_fetch()`
#' is.
#'
#' @inheritParams dw_api_fetch
#' @param ... The arguments of the fetch, each named, to compare with the
#'   record.
#' @param script Character. The script that makes the fetch, named in the
#'   message when there is no copy.
#' @param request Named list, for a source of your own: what its `fetch`
#'   asked for.
#' @return The content of the copy, as [dw_api_fetch()] returns it.
#' @examples
#' # A saved fetch, written by hand here in a temporary root, so it has no record
#' root <- tempfile("apis_")
#' dir.create(file.path(root, "_apis", "wb"), recursive = TRUE)
#' write.csv(data.frame(iso3c = "BFA", date = 2022, value = 22e6),
#'           file.path(root, "_apis", "wb", "wb_population.csv"), row.names = FALSE)
#' teamsRawData <- root; teamsRawDataCanonical <- root
#' suppressWarnings(dw_use_fetch("wb", "wb_population", script = "01_fetch.R", verbose = FALSE))
#' # No copy: it stops and names the script
#' try(dw_use_fetch("wb", "wb_gdp", script = "01_fetch.R"))
#' rm(teamsRawData, teamsRawDataCanonical)
#' @seealso [dw_api_fetch()], which makes the copy; [dw_api_inventory()], which lists the copies.
#' @family api
#' @export
dw_use_fetch <- function(api,
                         fetch_key,
                         ...,
                         script = NULL,
                         ext = NULL,
                         ignore_args = NULL,
                         fetched_at = NULL,
                         request = NULL,
                         verbose = NULL,
                         debug = NULL) {
	.dw_dots_named("dw_use_fetch", substitute(list(...)), "script = \"01_fetch.R\"")
	args <- list(...)
	live <- intersect(c("overwrite", "refresh", "fetch", "metadata", "takeover"), names(args))
	if (length(live)) {
		stop(sprintf("[cso_toolkit.dw_use_fetch] %s is not an argument of dw_use_fetch().\n  Why: it only reads a saved fetch; it never calls the API and replaces nothing.\n  Fix: leave it out here; use it in the call of dw_api_fetch() that makes the copy.",
		             live[[1]]), call. = FALSE)
	}
	if (identical(api, "wb_indicators")) .dw_wb_indicators_removed(fetch_key)
	own <- !is.null(request)
	if (own) args <- .dw_own_source(api, NULL, request, names(args))
	.dw_check_ignore_args(ignore_args, api, args, own)
	exts <- .dw_fetch_ext(api, ext, args)
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	.dw_check_fetch_options(api, exts, args)
	if (!is.null(fetched_at)) return(.dw_fetch_earlier(api, fetch_key, fetched_at, args, ignore_args, if (!is.null(ext)) exts, v, d, fn = "dw_use_fetch"))
	read <- .dw_fetch_saved(api, fetch_key, .dw_fetch_hits(api, fetch_key, ext, exts, args), exts, args, ignore_args, v, d, fn = "dw_use_fetch")
	if (is.null(read)) {
		path <- .dw_api_canonical_cache_path(api, fetch_key, exts[[1]])
		.dw_stop("FILE_NOT_FOUND", sprintf(
			"[cso_toolkit.dw_use_fetch] There is no saved fetch of %s/%s.\n  Looked for: %s\n  Why: this call only reads a saved fetch, and never calls the API.\n  Fix: check fetch_key; or, as the producer, run %s first, which makes the copy with dw_api_fetch().",
			api, fetch_key, path, if (is.null(script)) "the script that fetches it" else script), path = path)
	}
	read$x
}

#' Stop: the World Bank's list of indicators is no longer a source (#616)
#' @keywords internal
#' @noRd
.dw_wb_indicators_removed <- function(fetch_key) {
	old <- tryCatch(.dw_fetch_find("wb_indicators", fetch_key, "rds"), error = function(e) NA_character_)
	stop(paste0(
		"[cso_toolkit.dw_api_fetch] The source \"wb_indicators\" was removed in v0.21.0.\n",
		"  Why: R and Python fetched different lists under the same key.\n",
		"  Fix: read the list with wbstats::wb_indicators() (wbgapi in Python) and keep it with dw_save(). api = \"wb\", the data of an indicator, is not affected.",
		if (!is.na(old)) paste0("\n  The copy frozen before v0.21.0 is still at ", old, "; read it with dw_use().")), call. = FALSE)
}

#' Stop when `ignore_args` names something the call does not have
#' @keywords internal
#' @noRd
.dw_check_ignore_args <- function(ignore, api, args, own = FALSE) {
	if (is.null(ignore)) return(invisible())
	known <- union(names(.dw_fetch_args[[api]]), names(args))
	bad <- if (!is.character(ignore)) "(not text)"
	       # The record of a source of the caller's own can have more names.
	       else if (own) character(0) else ignore[!.dw_arg_name(ignore, known) %in% known]
	if (length(bad)) {
		stop(sprintf(
			"[cso_toolkit.dw_api_fetch] ignore_args names %s, which is not an argument of %s.\n  Fix: use the names of request arguments: %s.",
			paste(bad, collapse = ", "), api, paste(known, collapse = ", ")), call. = FALSE)
	}
}

# ============================================================================
# dw_api_cached -- removed in v0.21.0
# ============================================================================

# The helper the old-name stubs call is defined in dw_io.R. Every file with
# a stub carries this same guarded copy, so a stub also stops with its
# message when the file is sourced on its own, without dw_io.R; when
# dw_io.R or another such file was loaded first, these lines change
# nothing. A test checks that the copies match dw_io.R.
if (!exists(".dw_defunct", mode = "function", inherits = FALSE)) {
	.dw_defunct <- function(old, new, fix = NULL, since = "v0.20.0", same = TRUE) {
		if (is.null(fix)) fix <- sprintf("rename the call to %s().", new)
		stop(structure(class = c("defunctError", "error", "condition"), list(
			message = sprintf("[cso_toolkit.%s] %s() was removed in %s; use %s()%s.
  Fix: %s",
			                  old, old, since, new, if (same) ", the same function under its new name" else "", fix),
			call = NULL)))
	}
}

#' @rdname csotoolkit-defunct
#' @usage NULL
#' @export
dw_api_cached <- function(...) .dw_defunct("dw_api_cached", "dw_api_fetch",
	"call dw_api_fetch() with the same api and key: it reads the frozen copy, and in a reviewer session it never calls the API.",
	since = "v0.21.0", same = FALSE)

# ============================================================================
# dw_api_inventory — list the frozen fetches
# ============================================================================

#' List all frozen API fetches under the canonical root
#'
#' Walks `teamsRawDataCanonical/_apis/<api>/` and returns a row per frozen
#' file (excluding `.provenance.json` sidecars). When a sidecar is present,
#' its `metadata$fetched_at` is pulled into the result for auditability.
#'
#' @param api Character. Optional API filter; default `NULL` lists all.
#'
#' @return A data frame with columns `api`, `fetch_key`, `ext`, `size_bytes`,
#'   `mtime`, `fetched_at`, `age_days`, the whole days since then (`NA`
#'   when the time is not known), and `path`, the file, for [dw_use()]
#'   (`NA` when only the record was kept). Empty data frame when there are none. With
#'   `history = TRUE` also `fetched_by`, `sha256` (both from the record) and
#'   `current`, in the order of the fetch times. A fetch that brought the same
#'   data as the one after it has a row with size 0: only its record is kept,
#'   and `fetched_at =` still reads its data.
#'
#' @seealso [dw_api_fetch()] (freezes a fetch and
#'   reads one).
#' @family api
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#' @param history Logical. Also list the earlier copies, which an `overwrite`
#'   replaced and `_superseded/` keeps. Default `FALSE`: the current ones, with
#'   a message that says how many earlier ones there are and their size.
#' @examples
#' # Every frozen fetch under the canonical raw-data root
#' root <- tempfile("apis_")
#' dir.create(file.path(root, "_apis", "wb"), recursive = TRUE)
#' write.csv(data.frame(iso3c = "AAA", value = 1),
#'           file.path(root, "_apis", "wb", "wb_population.csv"), row.names = FALSE)
#' teamsRawData <- root; teamsRawDataCanonical <- root
#' dw_api_inventory(verbose = FALSE)[, c("api", "fetch_key", "ext")]
#' nrow(dw_api_inventory(api = "unsd_sdg", verbose = FALSE))
#' rm(teamsRawData, teamsRawDataCanonical)
#' @export
dw_api_inventory <- function(api = NULL, verbose = NULL, debug = NULL, history = FALSE) {
	root <- file.path(.try_get("teamsRawDataCanonical"), "_apis")
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	.dw_msg("dw_api_inventory", "scanning ", if (is.null(api)) "all APIs" else api, v = v)
	.dw_dbg("dw_api_inventory", "root=", root, d = d)
	if (!dir.exists(root)) return(data.frame())
	apis <- if (is.null(api)) list.dirs(root, recursive = FALSE, full.names = FALSE)
	        else api
	rows <- list()
	n_kept <- 0L
	kept_bytes <- 0
	for (a in apis) {
		versions <- .dw_fetch_versions(file.path(root, a))
		if (isTRUE(history) && length(versions)) {
			part <- function(k) vapply(versions, function(x) as.character(x[[k]]), "")
			versions <- versions[order(part("fetch_key"), part("stamp"), part("current"), method = "radix")]
		}
		for (x in versions) {
			fi <- file.info(if (x$there) x$path else paste0(x$path, ".provenance.json"), extra_cols = FALSE)
			size <- if (x$there) fi$size else 0
			if (!x$current) {
				n_kept <- n_kept + 1L
				kept_bytes <- kept_bytes + size
				if (!isTRUE(history)) next
			}
			row <- data.frame(
				api = a, fetch_key = x$fetch_key, ext = x$ext, size_bytes = size,
				mtime = format(fi$mtime), fetched_at = x$fetched_at, age_days = .dw_age_days(x$fetched_at),
				path = if (x$there) gsub("\\", "/", x$path, fixed = TRUE) else NA_character_, stringsAsFactors = FALSE)
			if (isTRUE(history)) row <- cbind(row, fetched_by = x$user, sha256 = x$sha256, current = x$current)
			rows[[length(rows) + 1L]] <- row
		}
	}
	if (n_kept) {
		.dw_msg("dw_api_inventory", n_kept, " earlier cop", if (n_kept == 1L) "y" else "ies", ", ",
		        sprintf("%.1f MB", kept_bytes / 1e6), if (!isTRUE(history)) "; history = TRUE lists them", v = v)
	}
	if (length(rows) == 0) return(data.frame())
	out <- do.call(rbind, rows)
	.dw_msg("dw_api_inventory", "found ", nrow(out), " frozen file(s)", v = v)
	out
}

# ============================================================================
# Per-API fetchers (internal)
# ============================================================================

#' HTTP GET / POST with the toolkit's error envelope
#'
#' Internal. R's counterpart of Python's `_http_call()`: every fetcher that
#' reads a URL goes through it, so a timeout, an unreachable host and an
#' HTTP status error say the same thing in both languages (step 4,
#' decision 5, docs/qa-audit-2026-12-05/decisions.md). Before, R showed
#' httr's, curl's or jsonlite's own message.
#'
#' @param method Character. `"GET"` or `"POST"`.
#' @param url Character. URL.
#' @param ... Passed to `httr::GET` / `httr::POST` (e.g.
#'   `config = httr::timeout(600)`).
#'
#' @return The `httr` response, when its status is below 400.
#'
#' @keywords internal
#' @noRd
.dw_http_call <- function(method, url, ...) {
	.require("httr")
	method <- toupper(method)
	verb <- switch(method, GET = httr::GET, POST = httr::POST)
	shown <- .dw_redact_url(url)   # a message goes to logs: no credential in it
	# Only curl's own errors are network failures, as Python catches only
	# requests' Timeout / ConnectionError; an argument error passes through
	# unchanged rather than being reported as an unreachable host.
	resp <- tryCatch(verb(url, ...), curl_error = function(e) {
		why <- conditionMessage(e)
		if (inherits(e, "curl_error_operation_timedout")) {
			.dw_stop("SOURCE_NO_ANSWER", sprintf(
				"[cso_toolkit.dw_api] HTTP %s timed out: %s\n  Underlying error: %s\n  Fix: retry later, or, for the sources that hand extra arguments to httr (sdmx_codelist, unsd_sdg, http), pass config = httr::timeout(600) to dw_api_fetch() (named: unnamed, it lands in another argument). If this is a UNICEF-laptop corporate-network issue, try a different network -- corporate proxies sometimes block long-lived API calls invisibly.",
				method, shown, why))
		}
		.dw_stop("SOURCE_NO_ANSWER", sprintf(
			"[cso_toolkit.dw_api] HTTP %s could not reach: %s\n  Underlying error: %s\n  Fix: verify network reachability; if on the UNICEF corporate network, try a personal hotspot or VPN. The corporate proxy may silently block this host.",
			method, shown, why))
	})
	if (httr::http_error(resp)) {
		body <- tryCatch(.dw_quiet(.dw_http_text(resp)), error = function(e) "")
		.dw_stop("SOURCE_REFUSED", sprintf(
			"[cso_toolkit.dw_api] HTTP %s %s returned status %s.\n  Body (truncated): %s\n  Fix: check the API's docs for that status code; common causes are bad query parameters (400), missing auth (401/403), a wrong path or fetch_key (404), or rate limiting (429).",
			method, shown, httr::status_code(resp), substr(body, 1, 300)))
	}
	resp
}

#' The body of a response as UTF-8 text
#'
#' Decodes the bytes by the charset the `Content-Type` header declares;
#' without one, as UTF-8 when they are valid UTF-8, and otherwise as Latin-1
#' with a warning (Python's `requests` also falls back to Latin-1 for text).
#' It never returns `NA`: `httr::content(as = "text", encoding = "UTF-8")`
#' did on one invalid byte, and the fetcher then returned, and froze, an
#' empty table.
#'
#' `resp` is forced first, so the request runs even when `content()` does not
#' look at its argument (as a test's mock may not).
#' @keywords internal
#' @noRd
.dw_http_text <- function(resp) {
	force(resp)
	bytes <- httr::content(resp, as = "raw")
	if (!length(bytes)) return("")
	txt <- rawToChar(bytes)
	ctype <- httr::headers(resp)[["content-type"]]
	charset <- if (length(ctype) == 1L && grepl("charset=", ctype, ignore.case = TRUE)) {
		sub("^.*charset=[\"']?([^;\"' ]+).*$", "\\1", ctype, ignore.case = TRUE)
	} else ""
	if (nzchar(charset)) {
		out <- suppressWarnings(tryCatch(iconv(txt, from = charset, to = "UTF-8"),
		                                 error = function(e) NA_character_))
		if (!is.na(out)) return(out)
	}
	if (validUTF8(txt)) {
		Encoding(txt) <- "UTF-8"
		return(txt)
	}
	.dw_warn("FETCH_NOT_UTF8", "dw_api",
		message = sprintf("The body from %s is not valid UTF-8%s; read as Latin-1.",
			if (is.null(resp$url)) "the server" else .dw_redact_url(resp$url), if (nzchar(charset)) paste0(" nor ", charset) else ""),
		why = "the source uses an older encoding and does not say which.",
		fix = "check the text (accented names especially); if the source uses another encoding, read it with api = \"http\" and convert with iconv().")
	iconv(txt, from = "latin1", to = "UTF-8")
}

#' UNESCO UIS API fetcher
#'
#' Internal. Builds the URL as `<base>/<endpoint>?key1=val1&...` and parses
#' the JSON response into a data frame, as Python does: the `records` member
#' when present, any top-level array (an empty one is a 0-row frame), or an
#' object of scalars (nulls included) as one row. Any other body is refused,
#' pointing to `api = "json_get"`.
#'
#' @param endpoint Character. UIS endpoint (e.g. `"indicators"`).
#' @param params Named list. Query parameters.
#' @param ... Refused: the source takes no other argument.
#'
#' @return Data frame.
#'
#' @keywords internal
#' @noRd
.api_fetch_uis <- function(..., endpoint = "indicators", params = list()) {
	if (...length()) {
		stop(sprintf("[cso_toolkit.dw_api/_fetch_uis] uis takes endpoint and params; got %s.\n  Fix: put a query parameter in params, e.g. params = list(indicator = \"299905\").",
		             paste(...names(), collapse = ", ")), call. = FALSE)
	}
	.require("jsonlite")
	.require("httr")
	base <- "https://api.uis.unesco.org/api/public/data/"
	url <- paste0(base, endpoint)
	if (length(params) > 0) {
		# URL-encode both keys and values so a param value containing
		# `&` / `=` / space / non-ASCII doesn't corrupt the query.
		# Backported from DW-Production; see B4 in
		# docs/dw-production-alignment-2026-05-25.md. A vector value repeats
		# its key (indicator=a&indicator=b), as requests does in Python;
		# recycling the names instead sent a value under the next key.
		vals <- lapply(params, as.character)
		qs <- paste(
			utils::URLencode(rep(names(params), lengths(vals)), reserved = TRUE),
			vapply(unlist(vals, use.names = FALSE), utils::URLencode, character(1), reserved = TRUE),
			sep = "=", collapse = "&"
		)
		url <- paste0(url, "?", qs)
	}
	txt <- .dw_http_text(.dw_http_call("GET", url))
	body <- tryCatch(jsonlite::fromJSON(txt), error = function(e) {
		stop(sprintf(
			"[cso_toolkit.dw_api/_fetch_uis] UIS API returned non-JSON body (URL: %s).\n  First 300 chars: %s\n  Fix: verify the endpoint name; the UIS API redirects bad endpoints to an HTML error page.",
			.dw_redact_url(url), substr(txt, 1, 300)), call. = FALSE)
	})
	# jsonlite tells an object from an array by its names: `{}` has
	# character(0), `[]` has NULL.
	is_object <- is.list(body) && !is.data.frame(body) && !is.null(names(body))
	frame <- NULL
	if (is_object && !is.null(body[["records"]])) {
		frame <- .dw_uis_frame(body[["records"]])
	} else if (!is_object) {
		frame <- .dw_uis_frame(body)
	} else if (all(vapply(body, function(v) is.null(v) || (is.atomic(v) && length(v) == 1L),
	                      logical(1)))) {
		# An object of scalars is one row (a null is NA); `{}` is one row with
		# no columns, as pandas makes it.
		row <- lapply(body, function(v) if (is.null(v)) NA else v)
		frame <- if (length(row)) {
			as.data.frame(row, stringsAsFactors = FALSE, check.names = FALSE)
		} else {
			structure(list(), names = character(0), row.names = 1L, class = "data.frame")
		}
	}
	if (!is.null(frame)) return(frame)
	stop(sprintf(
		"[cso_toolkit.dw_api/_fetch_uis] UIS endpoint '%s' returned a non-tabular response (top-level type %s).\n  Fix: fetch it with api=\"json_get\" and the full URL (frozen as .json), then build the frame from the parsed body. A different ext= does not help here: this fetcher only returns frames.",
		endpoint, if (is.list(body)) "object" else class(body)[[1]]), call. = FALSE)
}

#' A parsed JSON array as a data frame, as `pandas.DataFrame(list)` makes it
#'
#' Objects are rows; scalars are one column named `"0"`; arrays of arrays are
#' columns `"0"`, `"1"`, ...; an empty array is a 0 x 0 frame. `NULL` when
#' the array is none of these (it is refused by the caller).
#' @keywords internal
#' @noRd
.dw_uis_frame <- function(x) {
	if (is.data.frame(x)) return(x)
	if (is.list(x) && !length(x)) return(data.frame())
	if (is.matrix(x)) {
		out <- as.data.frame(x, stringsAsFactors = FALSE)
		names(out) <- as.character(seq_len(ncol(out)) - 1L)
		return(out)
	}
	if (is.atomic(x)) return(data.frame(`0` = x, check.names = FALSE, stringsAsFactors = FALSE))
	NULL
}

#' `rsdmx::readSDMX()`, or a stop that says to install it
#' @keywords internal
#' @noRd
.dw_read_sdmx <- function(...) {
	.require("rsdmx")
	rsdmx::readSDMX(...)
}

#' SDMX data fetcher (rsdmx)
#'
#' Internal. Generic SDMX data fetch via `rsdmx::readSDMX`. Returns a flat
#' data frame.
#'
#' @param providerId Character. SDMX provider id (e.g. `"UNICEF"`,
#'   `"OECD"`).
#' @param flowRef Character. Dataflow reference.
#' @param key Character. SDMX key (slash-separated dimension values).
#' @param version Character. Not sent on its own: `rsdmx` leaves it out of a
#'   data request, and `sdmx1`, in Python, takes it only inside `flowRef`
#'   (`"AGENCY,FLOW,VERSION"`). Given here, it raises a warning that says so.
#' @param start,end Character. Optional time bounds.
#' @param ... Passed to `rsdmx::readSDMX`.
#'
#' @return Data frame.
#'
#' @keywords internal
#' @noRd
.api_fetch_sdmx <- function(providerId, flowRef, key, ...,
                            version = NULL, start = NULL, end = NULL) {
	if (!is.null(version) && !grepl(",", flowRef, fixed = TRUE)) {
		.dw_warn("FETCH_VERSION_IGNORED", "dw_api",
			message = "sdmx: `version` is not sent on its own.",
			why = "the source takes a version only inside flowRef, so the answer is of its latest version.",
			fix = sprintf("put it in flowRef as 'AGENCY,FLOW,VERSION' (e.g. '%s,%s,%s'), or omit `version`.", providerId, flowRef, version))
	}
	as.data.frame(.dw_read_sdmx(providerId = providerId, resource = "data",
	                              flowRef = flowRef,
	                              key = key, start = start, end = end,
	                              verbose = FALSE, ...))
}

#' SDMX codelist fetcher (httr GET + JSON parse)
#'
#' Internal. Fetches an SDMX codelist and reshapes it to a
#' `(code, name, description)` tibble. Replaces the 14 hand-coded GETs in
#' `nt/00_fetch_codebook.R`.
#'
#' @param agency Character. SDMX agency (e.g. `"UNICEF"`).
#' @param codelist Character. Codelist id (e.g. `"CL_RESIDENCE"`).
#' @param version Character. Codelist version. Default `"1.0"`.
#' @param ... Passed to `httr::GET`.
#'
#' @return Tibble with `code`, `name`, `description`.
#'
#' @keywords internal
#' @noRd
.api_fetch_sdmx_codelist <- function(agency, codelist, ..., version = "1.0") {
	.require("httr")
	.require("tibble")
	url <- sprintf(
		"https://sdmx.data.unicef.org/ws/public/sdmxapi/rest/codelist/%s/%s/%s?format=sdmx-json&detail=full&references=none",
		agency, codelist, version
	)
	resp <- .dw_http_call("GET", url, ...)
	body <- httr::content(resp, as = "parsed", type = "application/json")
	codes <- tryCatch(body$data$codelists[[1]]$codes, error = function(e) NULL)
	if (is.null(codes)) {
		stop(sprintf(
			"[cso_toolkit.dw_api/_fetch_sdmx_codelist] Unexpected response shape (agency='%s', codelist='%s', version='%s').\n  Fix: verify agency / codelist / version spelling against https://sdmx.data.unicef.org/ -- a 200 OK with no codelists usually means the codelist doesn't exist at that version.",
			agency, codelist, version
		), call. = FALSE)
	}
	tibble::tibble(
		code = vapply(codes, function(x) x$id, character(1)),
		name = vapply(codes, function(x) x$names$en, character(1)),
		description = vapply(codes, function(x) {
			d <- x$description
			if (is.null(d))                              NA_character_
			else if (is.list(d) && !is.null(d$en))       d$en
			else if (is.character(d))                    d[1]
			else                                          NA_character_
		}, character(1))
	)
}

#' World Bank data fetcher (wbstats::wb_data)
#'
#' Internal.
#'
#' @param indicator Character. WDI indicator code(s).
#' @param start_date Numeric. Start year. Default `2000`.
#' @param end_date Numeric. End year. Default current year.
#' @param country Character. `"countries_only"` (the default),
#'   `"aggregates_only"`, `"all"` for both, or codes or names.
#' @param ... Passed to `wbstats::wb_data`.
#'
#' @return Tibble of WB indicator data.
#'
#' @keywords internal
#' @noRd
.api_fetch_wb <- function(indicator, ..., start_date = 2000,
                          end_date = as.numeric(format(Sys.Date(), "%Y")),
                          country = "countries_only") {
	.require("wbstats")
	wbstats::wb_data(indicator = indicator, country = country,
	                 start_date = start_date, end_date = end_date, ...)
}

#' ILO SDMX fetcher
#'
#' Internal. Thin wrapper around `rsdmx::readSDMX(providerId = "ILO")`.
#' `rsdmx` leaves `version` out of a data request, so it goes inside
#' `flowRef`, as Python sends it: `"ILO,<flowRef>,<version>"`. A `flowRef` with
#' commas is sent as given, and `version = NULL` sends none, so ILO serves its
#' latest.
#'
#' @param flowRef Character. ILO dataflow reference.
#' @param key Character. SDMX key.
#' @param version Character. Dataflow version. Default `"1.0"`; a version
#'   the caller gives is sent instead.
#' @param start,end Character. Optional time bounds.
#' @param ... Passed to `rsdmx::readSDMX`.
#'
#' @return Data frame.
#'
#' @keywords internal
#' @noRd
.api_fetch_ilo <- function(flowRef, key, ..., version = "1.0", start = NULL, end = NULL) {
	if (!is.null(version) && !grepl(",", flowRef, fixed = TRUE)) flowRef <- paste("ILO", flowRef, version, sep = ",")
	as.data.frame(.dw_read_sdmx(providerId = "ILO", resource = "data",
	                              flowRef = flowRef,
	                              key = key, start = start, end = end,
	                              verbose = FALSE, ...))
}

#' UNSD SDG API fetcher (httr POST with form-encoded seriesCodes)
#'
#' Internal. Posts an `application/x-www-form-urlencoded` body of
#' `seriesCodes=...` to the UNSD SDG API and parses the CSV response.
#'
#' @param series_codes Character vector. SDG series codes
#'   (e.g. `c("SL_DOM_TSPD", "SG_LGL_GENEQEMP")`).
#' @param endpoint Character. API endpoint. Default
#'   `"https://unstats.un.org/SDGAPI/v1/sdg/Series/DataCSV"`.
#' @param ... Passed to `httr::POST`.
#'
#' @return Tibble parsed from the CSV response.
#'
#' @keywords internal
#' @noRd
.api_fetch_unsd_sdg <- function(series_codes, ...,
                                endpoint = "https://unstats.un.org/SDGAPI/v1/sdg/Series/DataCSV") {
	.require("httr")
	.require("readr")
	if (length(series_codes) == 0) {
		stop("[cso_toolkit.dw_api/_fetch_unsd_sdg] `series_codes` is empty.\n  Fix: pass at least one SDG series code, e.g. series_codes = \"SL_DOM_TSPD\".",
		     call. = FALSE)
	}
	body_str <- paste0("seriesCodes=", series_codes, collapse = "&")
	resp <- .dw_http_call(
		"POST", endpoint,
		body = body_str,
		httr::add_headers(`Content-Type`   = "application/x-www-form-urlencoded",
		                  `Accept`         = "application/octet-stream"),
		...
	)
	.dw_cells_as_sent(I(.dw_http_text(resp)))
}

#' Read a fetched CSV or TSV with its cells as they were sent
#'
#' What is frozen is then the source's own text, as in Python and Stata, and
#' the rules of `dw_use()` for types and missing cells apply when the copy is
#' read. A caller who passes an option of the reader about types or missing
#' cells gets the reader's rules.
#'
#' @param source A path, or text in `I()`.
#' @param tab Is it a TSV?
#' @param ... The caller's options of `readr::read_csv()`.
#' @return Tibble.
#' @keywords internal
#' @noRd
.dw_cells_as_sent <- function(source, ..., tab = FALSE) {
	.require("readr")
	read <- if (tab) readr::read_tsv else readr::read_csv
	# Options that say how a file is laid out, not what its cells mean.
	layout <- c("skip", "n_max", "col_names", "comment", "quote", "skip_empty_rows", "name_repair", "col_select",
	            "progress", "num_threads", "lazy", "id")
	if (!all(...names() %in% layout) || ...length() > length(...names())) return(read(source, show_col_types = FALSE, ...))
	x <- read(source, show_col_types = FALSE, col_types = readr::cols(.default = readr::col_character()),
	          na = character(), trim_ws = FALSE, ...)
	attr(x, "dw_as_sent") <- TRUE
	x
}

#' What to freeze of a table whose cells are as they were sent
#'
#' A CSV or TSV copy keeps them: the rules of `dw_use()` apply when it is
#' read. A copy in a format that has types, such as `parquet`, would hold
#' every column as text, so the rules apply before it is written.
#'
#' @param x What the source gave.
#' @param fetch_key,ext The key and the file extension of the copy.
#' @return `x`, or the table with its types.
#' @keywords internal
#' @noRd
.dw_cells_settled <- function(x, fetch_key, ext) {
	if (!is.data.frame(x) || !isTRUE(attr(x, "dw_as_sent"))) return(x)
	attr(x, "dw_as_sent") <- NULL
	if (ext %in% c("csv", "tsv")) return(x)
	d <- tempfile("dw_fetch_")
	dir.create(d)
	on.exit(unlink(d, recursive = TRUE))
	f <- file.path(d, paste0(basename(fetch_key), ".csv"))
	.write_csv(x, f, sep = ",", compress = FALSE, dialect = "fwrite")
	as.data.frame(.read_csv(f, sep = ","))
}

#' Pinned-commit GitHub raw fetcher
#'
#' Internal. Fetches `https://raw.githubusercontent.com/<owner>/<repo>/<ref>/<path>`
#' and goes by the file extension: a `.csv` or `.tsv` is parsed into a table;
#' anything else is returned as text, to be kept as it was sent.
#'
#' @param owner_repo Character. `"owner/repo"` slug.
#' @param ref Character. Branch name, tag, or commit sha. Default `"main"`.
#' @param path Character. File path within the repo.
#' @param ... Passed to the reader of a table. For any other file they are
#'   options of the reader that opens the frozen copy.
#'
#' @return Tibble, or the text (`dw_frozen_text`).
#'
#' @keywords internal
#' @noRd
.api_fetch_github_raw <- function(owner_repo, ..., ref = "main", path = NULL) {
	if (is.null(path)) {
		stop("[cso_toolkit.dw_api/_fetch_github_raw] `path` is required.\n  Fix: pass path = \"AU.csv\" (or similar) -- the file path within the repo at the pinned ref.",
		     call. = FALSE)
	}
	.require("readr")
	url <- sprintf("https://raw.githubusercontent.com/%s/%s/%s",
	               owner_repo, ref, path)
	ext <- tolower(tools::file_ext(path))
	txt <- .dw_http_text(.dw_http_call("GET", url))
	switch(ext,
		csv  = .dw_cells_as_sent(I(txt), ...),
		tsv  = .dw_cells_as_sent(I(txt), ..., tab = TRUE),
		json = .dw_json_text(txt, url, "github_raw"),
		.dw_frozen_text(txt)
	)
}

#' Generic HTTP GET returning text
#'
#' Internal.
#'
#' @param url Character. URL to GET.
#' @param headers Named list. HTTP headers.
#' @param ... Passed to `httr::GET`.
#'
#' @return The body, decoded as UTF-8 text (`dw_frozen_text`).
#'
#' @keywords internal
#' @noRd
.api_fetch_http <- function(url, ..., headers = list()) {
	.require("httr")
	.dw_frozen_text(.dw_http_text(.dw_http_call("GET", url, do.call(httr::add_headers, headers), ...)))
}

#' The body as text to freeze, once it is known to be JSON
#' @keywords internal
#' @noRd
.dw_json_text <- function(txt, url, source) {
	.require("jsonlite")
	tryCatch(jsonlite::parse_json(txt), error = function(e) {
		stop(sprintf(
			"[cso_toolkit.dw_api/_fetch_%s] Could not read JSON from %s.\n  Underlying error: %s\n  Fix: verify the URL and that it returns JSON; some endpoints redirect to HTML when bad parameters are sent.",
			source, .dw_redact_url(url), conditionMessage(e)
		), call. = FALSE)
	})
	.dw_frozen_text(txt)
}

#' Generic JSON GET returning the text it was sent
#'
#' Internal.
#'
#' @param url Character. URL to GET.
#' @param ... Options of `jsonlite::fromJSON`, which reads the frozen copy.
#'
#' @return The text (`dw_frozen_text`); the caller gets it parsed.
#'
#' @keywords internal
#' @noRd
.api_fetch_json_get <- function(url, ...) {
	.require("jsonlite")
	if (!grepl("^https?://", url, ignore.case = TRUE)) {
		stop(sprintf(
			"[cso_toolkit.dw_api/_fetch_json_get] json_get reads an http(s) URL; got '%s'.\n  Fix: read a local JSON file with jsonlite::fromJSON() (or dw_use()); json_get, as in Python, only fetches over HTTP.",
			url), call. = FALSE)
	}
	.dw_json_text(.dw_http_text(.dw_http_call("GET", url)), url, "json_get")
}

#' Generic CSV-at-a-URL GET returning a parsed data frame
#'
#' Internal. For flat CSV endpoints that `github_raw` (GitHub-only) and
#' `http` (the text) do not cover -- SDMX REST-CSV, World
#' Bank Data360 file URLs, ILOSTAT rplumber `format=.csv`. The parsed table
#' is frozen.
#'
#' @param url Character. URL returning CSV.
#' @param ... Passed to `readr::read_csv`.
#'
#' @return data.frame.
#'
#' @keywords internal
#' @noRd
.api_fetch_csv <- function(url, ...) {
	.require("readr")
	# An http(s) URL goes through .dw_http_call() for the error envelope; a
	# local path is read directly, as in Python.
	source <- if (grepl("^https?://", url, ignore.case = TRUE)) {
		I(.dw_http_text(.dw_http_call("GET", url)))
	} else url
	as.data.frame(.dw_cells_as_sent(source, ...))
}

# ============================================================================
# Example usage (in a sector script)
# ============================================================================
#
# # source() is unnecessary; profile auto-loads dw_io.R + dw_api.R.
#
# # UIS entrance ages (replaces fromJSON("...uis...indicator=299905"))
# entrance_age_primary <- dw_api_fetch(
#   api      = "uis",
#   endpoint = "indicators",
#   params   = list(indicator = "299905"),
#   fetch_key = "uis_entrance_age_primary"
# )
#
# # SDMX codelist (replaces the 14 hand-coded GETs in nt/00_fetch_codebook.R)
# codebook_residence <- dw_api_fetch(
#   api       = "sdmx_codelist",
#   agency    = "UNICEF",
#   codelist  = "CL_RESIDENCE",
#   version   = "1.0",
#   fetch_key = "sdmx_codelist_UNICEF_CL_RESIDENCE_1_0"
# )
#
# # World Bank Learning Poverty (replaces wb_data)
# lp_data <- dw_api_fetch(
#   api        = "wb",
#   indicator  = c("SE.LPV.PRIM","SE.LPV.PRIM.FE","SE.LPV.PRIM.MA"),
#   start_date = 2000,
#   end_date   = 2025,
#   fetch_key  = "wb_learning_poverty_primary"
# )
#
# # UNSD SDG API
# sdg_series <- dw_api_fetch(
#   api          = "unsd_sdg",
#   series_codes = c("SG_XPD_PR", "SG_XPD_PR_EDUC"),
#   fetch_key    = "unsd_sdg_xpd_pr"
# )
#
# # Pinned-commit GitHub regional metadata
# regions <- dw_api_fetch(
#   api        = "github_raw",
#   owner_repo = "unicef-drp/Country-and-Region-Metadata",
#   ref        = "main",
#   path       = "output/UNICEF_REP_REG_GLOBAL.csv",
#   fetch_key  = "github_unicef_regions_global"
# )
#
# # Inventory all frozen fetches:
# dw_api_inventory()
# # api  fetch_key                                       ext  size   mtime               fetched_at
# # wb   wb_learning_poverty_primary                     csv  142136 2026-05-23 16:42    2026-05-23T16:42:31Z
# # sdmx_codelist  sdmx_codelist_UNICEF_CL_RESIDENCE_1_0 csv  528    2026-05-23 16:43    2026-05-23T16:43:02Z
# # ...
#
# # A producer replaces a copy (Database Manager):
# lp_data <- dw_api_fetch(api = "wb", indicator = c(...), overwrite = TRUE,
#                        fetch_key = "wb_learning_poverty_primary")
