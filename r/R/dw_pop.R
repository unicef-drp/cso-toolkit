# =============================================================================
# dw_pop -- population by country, from the UN or the World Bank
# =============================================================================
#
# A denominator for a rate, or a weight for a regional average. The default
# source is the UN Population Division: totals, by sex and by single age, as
# estimates or projections, read from the UNICEF Data Warehouse; the scenarios
# other than the medium come from the Division's own file. `source = "wb"` is
# the World Bank's total population (`SP.POP.TOTL`).
#
# Mode contract: every read goes through `dw_api_fetch()` -- a producer's
# session fetches and freezes, a reviewer's reads the frozen copy only.
#
# Python sibling: `python/src/dw_pop.py`. Stata sibling: `stata/src/dw_pop.ado`.

#' Population by country, from the UN or the World Bank
#'
#' The population of each country: a denominator for a rate, or a weight for a
#' regional average.  The default source is the UN Population Division, by age
#' and sex, as estimates or projections.  `source = "wb"` gives the World
#' Bank's total population, the only source up to v0.24.0.
#'
#' A projection has to be asked for: a year after the latest estimate stops
#' unless `type` has `"projection"`.  The scenario is then the medium one,
#' unless `scenario` names another.
#'
#' Every call shows a note, `POP_OPTIONS`, with all the options it used and
#' marks the ones left at their defaults.  The same values are in
#' `attr(x, "dw_pop_options")` and in [dw_warnings()].  Three warnings can
#' follow:
#'
#' \itemize{
#'   \item `POP_SOURCE_DEFAULT`: `source` is not given, so the figures are the
#'     UN's and no longer the World Bank's.
#'   \item `POP_AGES_DIFFER`: the single ages of a country do not add up to
#'     its total.  It says by how much; the figures are returned as published.
#'   \item `POP_SCENARIOS_DIFFER`: the UN's file of scenarios and the
#'     warehouse do not have the same medium projection for a country.
#' }
#'
#' The UN figures are those of the World Population Prospects 2024.  The
#' medium scenario comes from the UNICEF Data Warehouse, and the others from
#' the UN Population Division's own file.  Every read goes through
#' [dw_api_fetch()]: a producer's session fetches and freezes, a reviewer's
#' session reads the frozen copy.  The totals are one file of about 14 MB;
#' single ages are one file for each year, of about 25 MB.
#'
#' @param year Numeric or `NULL`.  Year (or years) to return.  Default
#'   `NULL` is the year of the UN's latest estimate, or each country's latest
#'   year with `source = "wb"`.  A projection needs a year.
#' @param indicator Character.  World Bank indicator code, only with
#'   `source = "wb"`.  Default `"SP.POP.TOTL"` (total population).
#' @param countries Character or `NULL`.  ISO3 codes to keep.  Default `NULL`
#'   returns every country and area.
#' @param overwrite Logical.  When `TRUE` and the session is in producer
#'   mode, force a live fetch and replace the frozen copy.  Default
#'   `FALSE` (the frozen copy first).
#' @param fetch_key Character.  Name of the World Bank's frozen file, without
#'   its extension, only with `source = "wb"`.  Default
#'   `"wb_population_sp_pop_totl"`.
#' @param source `"un"` (default) or `"wb"`.
#' @param age Character or `NULL`.  One or more age ranges: `"6-11"`, `"65+"`,
#'   `"5"`.  Single ages from 0 to 100 and over are added up.  Default `NULL`
#'   is all ages, without a column `AGE`.
#' @param sex `"F"`, `"M"`, `"_T"`, or several of them.  Default `NULL` is both
#'   sexes together, without a column `SEX`.
#' @param type `"estimate"` (default), `"projection"`, or both for a series
#'   that goes from one to the other.
#' @param scenario One or more scenarios of a projection.  Default `"medium"`.
#'   The others are `"high"`, `"low"`, `"constant_fertility"`,
#'   `"instant_replacement"`, `"zero_migration"`, `"constant_mortality"`,
#'   `"no_change"`, `"momentum"`, `"instant_replacement_zero_migration"`,
#'   `"no_fertility_below_18"`, `"accelerated_abr_decline"` and
#'   `"accelerated_abr_decline_recovery"` (ABR is the adolescent birth rate);
#'   they have no figures by age.
#' @param refresh,cache_key Renamed `overwrite` and `fetch_key` in v0.21.0;
#'   a call that uses them stops.
#'
#' @return A tibble with `REF_AREA`, `TIME_PERIOD`, `SEX` and `AGE` when they
#'   are asked for, `OBS_VALUE` in persons, `TYPE` (`"estimate"` or
#'   `"projection"`) and, when a projection is asked for, `SCENARIO`.  With
#'   `source = "wb"`: `REF_AREA`, `TIME_PERIOD` and `OBS_VALUE`.  Sorted by
#'   country and year.
#'
#' @examples
#' # Read the frozen UN population; here the copy is written by hand in a
#' # temporary root, with made-up figures, and the network is off
#' root <- tempfile("pop_")
#' dir.create(file.path(root, "_apis", "csv"), recursive = TRUE)
#' write.csv(data.frame(REF_AREA = rep(c("BFA", "MLI"), each = 3), SEX = "_T", AGE = "_T",
#'                      TIME_PERIOD = c(2022, 2023, 2030),
#'                      OBS_VALUE = c(22000, 23000, 27000, 22500, 23500, 29000),
#'                      UNIT_MULTIPLIER = 3, OBS_STATUS = c("A", "A", "PR")),
#'           file.path(root, "_apis", "csv", "un_population_total.csv"),
#'           row.names = FALSE)
#' teamsRawData <- root; teamsRawDataCanonical <- root; dw_apis_allowed <- FALSE
#'
#' # The latest estimate, then a projection, which has to be asked for
#' suppressWarnings(dw_pop(source = "un", verbose = FALSE))
#' x <- suppressWarnings(dw_pop(source = "un", year = 2030, type = "projection",
#'                              countries = "MLI", verbose = FALSE))
#' x
#' attr(x, "dw_pop_options")$defaults   # the options that nobody set
#' rm(teamsRawData, teamsRawDataCanonical, dw_apis_allowed)
#'
#' \dontrun{
#' # In a producer session with dw_apis_allowed, a missing copy is fetched
#' dw_pop(year = 2023, age = "6-11", sex = c("F", "M"))
#' dw_pop(year = 2020:2030, type = c("estimate", "projection"))
#' dw_pop(year = 2030, type = "projection", scenario = c("low", "medium", "high"))
#' dw_pop(source = "wb")   # as up to v0.24.0
#' }
#' @seealso [dw_aggregate_groupings()] for the standard group-aggregate
#'   workflow that consumes `dw_pop()` output;
#'   [dw_api_fetch()] for the frozen copies underneath.
#' @family demographics
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#' @export
dw_pop <- function(year      = NULL,
                   indicator = NULL,
                   countries = NULL,
                   overwrite = FALSE,
                   fetch_key = NULL,
                   verbose   = NULL,
                   debug     = NULL,
                   source    = "un",
                   age       = NULL,
                   sex       = NULL,
                   type      = "estimate",
                   scenario  = "medium",
                   refresh, cache_key) {

	.dw_args_renamed("dw_pop", c(refresh = "overwrite", cache_key = "fetch_key"),
	                 c(!missing(refresh), !missing(cache_key)))
	.dw_reviewer_no_overwrite("dw_pop", "a frozen fetch", overwrite)
	vd <- .dw_vd(verbose, debug)
	unset <- c(source = missing(source), type = missing(type), scenario = missing(scenario))
	out <- .dw_pop_get("dw_pop", source, year, age, sex, countries, indicator, fetch_key,
	                   overwrite, vd$v, vd$d, type, if (missing(scenario)) NULL else scenario)
	opt <- .dw_pop_options(source, type, scenario, year, age, sex, countries, indicator, unset)
	.dw_warn("POP_OPTIONS", "dw_pop", paste0(.dw_pop_line(opt), "."),
	         "The figures depend on these options, the ones left at their defaults included.",
	         "Nothing to fix. Name an option in the call to choose another value.")
	if (unset[["source"]]) .dw_pop_unnamed("dw_pop", "source")
	.dw_msg("dw_pop", "returned ", nrow(out), " rows", v = vd$v)
	attr(out, "dw_pop_options") <- opt
	out
}

# The options of a call, for the note and for a program: each value as it was
# used, and `defaults`, the names of the ones that nobody set.
.dw_pop_options <- function(source, type, scenario, year, age, sex, countries, indicator, unset) {
	un <- source == "un"
	or <- function(x, default) if (is.null(x)) default else x
	opt <- list(source = source, type = type)
	if ("projection" %in% type) opt$scenario <- scenario
	opt$year <- or(year, if (un) "latest estimate" else "latest")
	if (un) { opt$age <- or(age, "all ages"); opt$sex <- or(sex, "_T") }
	opt$countries <- or(countries, "all")
	if (!un) opt$indicator <- or(indicator, "SP.POP.TOTL")
	left <- c(names(unset)[unset], c("year", "age", "sex", "countries", "indicator")[
		c(is.null(year), is.null(age), is.null(sex), is.null(countries), is.null(indicator))])
	opt$defaults <- intersect(names(opt), left)
	opt
}

.dw_pop_line <- function(opt) {
	one <- function(n) {
		x <- opt[[n]]
		if (length(x) > 6L) x <- if (is.numeric(x)) sprintf("%d to %d (%d years)", as.integer(min(x)), as.integer(max(x)), length(x)) else paste(length(x), "values")
		paste0(n, "=", paste(x, collapse = ","), if (n %in% opt$defaults) " (default)")
	}
	paste(vapply(setdiff(names(opt), "defaults"), one, ""), collapse = "; ")
}

.dw_pop_unnamed <- function(fn, arg) {
	.dw_warn("POP_SOURCE_DEFAULT", fn, paste0("`", arg, "` is not given, so the population is the UN's."),
	         "Before v0.25.0 it was the World Bank's, and the two differ for some countries.",
	         paste0("Pass ", arg, " = \"un\" to confirm, or ", arg, " = \"wb\" for the figures of before."))
}

# The UN figures as the UNICEF Data Warehouse serves them. The totals of every
# year are one file; single ages are a file for each year, about 25 MB.
.dw_pop_url <- "https://sdmx.data.unicef.org/ws/public/sdmxapi/rest/data/"

#' Population from one source, with the options it used
#'
#' The work of [dw_pop()], without its note and its warning, so that
#' [dw_aggregate_groupings()] follows the same rules and says so once.
#' There the arguments are `pop_source` and `pop_type`, and the messages name
#' them so.
#' @return The table.
#' @keywords internal
#' @noRd
.dw_pop_get <- function(fn, source = "un", year = NULL, age = NULL, sex = NULL, countries = NULL,
                        indicator = NULL, fetch_key = NULL, overwrite = FALSE, v = FALSE, d = FALSE,
                        type = "estimate", scenario = NULL) {
	.cso_require("dplyr", where = fn)
	bad <- function(...) stop(sprintf("[cso_toolkit.%s] ", fn), ..., call. = FALSE)
	src <- if (fn == "dw_aggregate_groupings") "pop_source" else "source"
	typ <- if (fn == "dw_aggregate_groupings") "pop_type" else "type"
	if (!is.character(source) || length(source) != 1L || !source %in% c("un", "wb")) {
		bad("`", src, "` must be \"un\" or \"wb\".\n  Fix: pass ", src, " = \"un\" (UN Population Division) or ", src, " = \"wb\" (World Bank).")
	}
	if (!is.null(sex) && (!is.character(sex) || !length(sex) || !all(sex %in% c("F", "M", "_T")))) {
		bad("`sex` must be \"F\", \"M\" or \"_T\", or several of them.\n  Fix: pass, for example, sex = c(\"F\", \"M\").")
	}
	if (!is.character(type) || !length(type) || !all(type %in% c("estimate", "projection"))) {
		bad("`", typ, "` must be \"estimate\", \"projection\" or both.\n  Fix: pass, for example, ", typ, " = \"projection\".")
	}
	proj <- "projection" %in% type
	if (source == "wb" && proj) {
		bad("The World Bank source has no projections here.\n  Fix: leave `", typ, "` out, or pass ", src, " = \"un\".")
	}
	if (!is.null(scenario)) {
		if (!proj) bad("`scenario` belongs to a projection, and this call asks for estimates.\n  Fix: pass type = \"projection\" with it, or leave it out.")
		if (!is.character(scenario) || !length(scenario) || !all(scenario %in% names(.dw_pop_scenarios))) {
			bad("`scenario` must be one or more of ", paste(names(.dw_pop_scenarios), collapse = ", "), "; got ",
			    paste(setdiff(scenario, names(.dw_pop_scenarios)), collapse = ", "), ".\n  Fix: pass, for example, scenario = \"high\".")
		}
		if (!is.null(age) && any(scenario != "medium")) {
			bad("Only the medium scenario has figures by age here.\n  Fix: leave `age` out, or pass scenario = \"medium\".")
		}
	}
	if (proj && is.null(year)) {
		bad("A projection needs a year.\n  Fix: ", if (typ == "type") "pass, for example, year = 2030."
		    else "give the data a TIME_PERIOD with the years, or pass pop_type = \"estimate\".")
	}
	if (source == "wb" && (!is.null(age) || !is.null(sex))) {
		bad("The World Bank source has total population only, without `age` or `sex`.\n  Fix: leave them out, or pass source = \"un\".")
	}
	if (source == "un" && (!is.null(indicator) || !is.null(fetch_key))) {
		bad("`indicator` and `fetch_key` belong to the World Bank source, and the default source is now the UN.\n  Fix: pass source = \"wb\" with them, or leave them out.")
	}
	year <- if (!is.null(year)) as.integer(year)
	if (source == "wb") {
		.dw_pop_wb(year, if (is.null(indicator)) "SP.POP.TOTL" else indicator, countries, overwrite,
		           if (is.null(fetch_key)) "wb_population_sp_pop_totl" else fetch_key, v, d)
	} else .dw_pop_un(fn, year, .dw_pop_ages(age, bad), sex, countries, overwrite, v, d, type,
	                  if (is.null(scenario)) "medium" else unique(scenario), typ)
}

# `age` as a list of first and last ages: "6-11", "15", "100+", "0-100+".
.dw_pop_ages <- function(age, bad) {
	if (is.null(age)) return(NULL)
	age <- trimws(as.character(age))
	one <- function(a) {
		m <- regmatches(a, regexec("^([0-9]{1,3})(-([0-9]{1,3})(\\+)?|(\\+))?$", a))[[1]]
		if (!length(m)) return(NULL)
		from <- as.integer(m[2])
		to <- if (nzchar(m[6])) 100L else if (nzchar(m[4])) as.integer(m[4]) else from
		if (nzchar(m[5]) && to != 100L) return(NULL)
		# The last group is 100 and over, so 100 without a plus is not an age.
		if (to > 100L || from > to || (to == 100L && !nzchar(m[5]) && !nzchar(m[6]))) return(NULL)
		c(from, to)
	}
	r <- lapply(age, one)
	if (!length(age) || any(vapply(r, is.null, NA))) {
		bad("`age` must be ages or ranges from 0 to 100+; got ", paste(age[vapply(r, is.null, NA)], collapse = ", "),
		    ".\n  Fix: pass, for example, age = \"5\", \"6-11\", \"65+\" or c(\"0-4\", \"15-49\").")
	}
	stats::setNames(r, age)
}

# One fetch of the warehouse, countries and areas only, in persons.
.dw_pop_read <- function(fn, key, path, overwrite, v, d) {
	raw <- as.data.frame(dw_api_fetch(api = "csv", fetch_key = key, url = paste0(.dw_pop_url, path),
	                                  overwrite = overwrite, verbose = v, debug = d))
	need <- c("REF_AREA", "SEX", "AGE", "TIME_PERIOD", "OBS_VALUE", "UNIT_MULTIPLIER", "OBS_STATUS")
	if (!all(need %in% names(raw))) {
		stop(sprintf("[cso_toolkit.%s] Unexpected answer from the UNICEF Data Warehouse: missing column(s) %s.\n  Fix: re-run with `overwrite = TRUE` to fetch it again, or open the frozen file.",
		             fn, paste(setdiff(need, names(raw)), collapse = ", ")), call. = FALSE)
	}
	# A code of three capital letters is a country or an area; the regions and
	# groups that the warehouse also has are longer.
	raw <- raw[grepl("^[A-Z]{3}$", raw$REF_AREA), need, drop = FALSE]
	raw$TIME_PERIOD <- suppressWarnings(as.integer(raw$TIME_PERIOD))
	# The source has thousands with three decimals: whole persons.
	raw$OBS_VALUE <- round(suppressWarnings(as.numeric(raw$OBS_VALUE)) * 10^suppressWarnings(as.numeric(raw$UNIT_MULTIPLIER)))
	raw$TYPE <- ifelse(raw$OBS_STATUS == "PR", "projection", "estimate")
	raw[!is.na(raw$TIME_PERIOD) & !is.na(raw$OBS_VALUE), , drop = FALSE]
}

.dw_pop_un <- function(fn, year, ages, sex, countries, overwrite, v, d, type, scenario, typ) {
	get <- function(key, path) .dw_pop_read(fn, key, path, overwrite, v, d)
	total <- get("un_population_total", "UNICEF,DM_PROJECTIONS/.DM_POP_TOT._T._T._T?format=csv")
	last <- max(total$TIME_PERIOD[total$TYPE == "estimate"])   # the last year that is not a projection
	span <- range(total$TIME_PERIOD)
	years <- if (is.null(year)) last else sort(unique(year[!is.na(year)]))
	covered <- years >= span[1] & years <= span[2] &
		((years <= last & "estimate" %in% type) | (years > last & "projection" %in% type))
	if (!all(covered)) {
		no <- function(...) stop(sprintf("[cso_toolkit.%s] ", fn), ..., call. = FALSE)
		off <- years[!covered]; list <- paste(off, collapse = ", ")
		if (any(off < span[1] | off > span[2])) {
			no("The UN has no population for ", paste(off[off < span[1] | off > span[2]], collapse = ", "),
			   "; its years are ", span[1], " to ", span[2], ".\n  Fix: pass a year in that range.")
		}
		if (any(off > last)) {
			no("The UN's last estimate is for ", last, "; ", list, " would be a projection.\n  Fix: pass ", typ, " = \"projection\" to ask for it, or ", typ, " = c(\"estimate\", \"projection\") for a series with both.")
		}
		no("The UN has estimates, not projections, up to ", last, "; the call asks for ", list,
		   ".\n  Fix: pass ", typ, " = \"estimate\", or ", typ, " = c(\"estimate\", \"projection\") for a series with both.")
	}
	if (is.null(ages)) {
		x <- total
		if (!is.null(sex) && any(sex != "_T")) {
			x <- rbind(x, get("un_population_total_by_sex", "UNICEF,DM_PROJECTIONS/.DM_POP_TOT._T.F+M._T?format=csv"))
		}
		x <- x[x$TIME_PERIOD %in% years, , drop = FALSE]
		x$SCENARIO <- ifelse(x$TYPE == "projection", "medium", "estimate")
		if (any(scenario != "medium") && any(years > last)) {
			x <- rbind(x, .dw_pop_other(fn, x, total, years[years > last], countries, overwrite, v, d))
		}
		x <- x[x$SCENARIO %in% c("estimate", scenario), , drop = FALSE]
	} else {
		x <- do.call(rbind, lapply(years, function(y) {
			.dw_pop_sum(fn, get(sprintf("un_population_age_%d", y), sprintf(
				"UNPD,%s/.DM_POP_TOT_AGE...?format=csv&startPeriod=%d&endPeriod=%d",
				c("UNPD_DM_PROJECTIONS", "UNPD_DEMOGRAPHY")[1L + (y <= last)], y, y)), ages, total, countries)
		}))
		if (!is.null(x)) x$SCENARIO <- ifelse(x$TYPE == "projection", "medium", "estimate")
	}
	if (!is.null(countries)) x <- x[x$REF_AREA %in% countries, , drop = FALSE]
	x <- x[x$SEX %in% (if (is.null(sex)) "_T" else sex), , drop = FALSE]
	at <- if (is.null(ages)) match(x$SCENARIO, scenario, 0L) else match(x$AGE, names(ages))
	x <- x[order(x$REF_AREA, x$TIME_PERIOD, x$SEX, at, method = "radix"), , drop = FALSE]
	dplyr::as_tibble(x[c("REF_AREA", "TIME_PERIOD", if (!is.null(sex)) "SEX", if (!is.null(ages)) "AGE", "OBS_VALUE", "TYPE",
	                    if ("projection" %in% type) "SCENARIO")])
}

# The UN's scenarios, by the names that `scenario` takes. The prediction
# intervals of the same file are not scenarios and are left out.
.dw_pop_scenarios <- c(
	medium = "Medium",
	high = "High",
	low = "Low",
	constant_fertility = "Constant fertility",
	instant_replacement = "Instant replacement",
	zero_migration = "Zero migration",
	constant_mortality = "Constant mortality",
	no_change = "No change",
	momentum = "Momentum",
	instant_replacement_zero_migration = "Instant replacement zero migration",
	no_fertility_below_18 = "No fertility below age 18",
	accelerated_abr_decline = "Accelerated ABR decline",
	accelerated_abr_decline_recovery = "Accelarated ABR decline w/rec."
)
.dw_pop_wpp <- "WPP2024_TotalPopulationBySex.csv.gz"
.dw_pop_wpp_url <- "https://population.un.org/wpp/assets/Excel%20Files/1_Indicator%20(Standard)/CSV_FILES/"

# The UN Population Division's own file, about 17 MB: the warehouse has the
# medium scenario only. The figures stay the text that the UN wrote, so that
# the frozen copy is the same whichever language fetched it.
.dw_pop_wpp_file <- function() {
	to <- tempfile(fileext = ".csv.gz")
	.dw_http_call("GET", paste0(.dw_pop_wpp_url, .dw_pop_wpp), httr::write_disk(to), httr::timeout(600))
	to
}
.dw_pop_wpp_table <- function() {
	path <- .dw_pop_wpp_file()
	on.exit(unlink(path), add = TRUE)
	keep <- c("ISO3_code", "Variant", "Time", "PopMale", "PopFemale", "PopTotal")
	head <- names(utils::read.csv(path, nrows = 1L, check.names = FALSE, fileEncoding = "UTF-8-BOM"))
	x <- utils::read.csv(path, colClasses = ifelse(head %in% keep, "character", "NULL"),
	                     fileEncoding = "UTF-8-BOM", na.strings = character())
	x <- x[nzchar(x$ISO3_code) & x$Variant %in% .dw_pop_scenarios, keep, drop = FALSE]
	rownames(x) <- NULL
	x
}

# The other scenarios, for the countries and areas of the warehouse.
.dw_pop_other <- function(fn, like, total, years, countries, overwrite, v, d) {
	w <- as.data.frame(dw_api_fetch(api = "un_wpp", fetch_key = "un_population_scenarios", fetch = .dw_pop_wpp_table,
	                                request = list(file = .dw_pop_wpp), overwrite = overwrite, verbose = v, debug = d))
	need <- c("ISO3_code", "Variant", "Time", "PopMale", "PopFemale", "PopTotal")
	if (!all(need %in% names(w))) {
		stop(sprintf("[cso_toolkit.%s] Unexpected answer from the UN Population Division: missing column(s) %s.\n  Fix: re-run with `overwrite = TRUE` to fetch it again, or open the frozen file.",
		             fn, paste(setdiff(need, names(w)), collapse = ", ")), call. = FALSE)
	}
	w <- w[w$Time %in% years & w$ISO3_code %in% total$REF_AREA, , drop = FALSE]
	if (!is.null(countries)) w <- w[w$ISO3_code %in% countries, , drop = FALSE]
	persons <- function(x) round(as.numeric(x) * 1000)
	m <- w[w$Variant == "Medium", , drop = FALSE]
	m$file <- persons(m$PopTotal)
	m$here <- total$OBS_VALUE[match(paste(m$ISO3_code, m$Time), paste(total$REF_AREA, total$TIME_PERIOD))]
	# Both are rounded to one person.
	m <- m[!is.na(m$here) & abs(m$file - m$here) > 2, , drop = FALSE]
	m <- m[order(m$ISO3_code, -m$Time, method = "radix"), , drop = FALSE]
	m <- m[!duplicated(m$ISO3_code), , drop = FALSE]   # the last year of each country
	if (nrow(m)) {
		n1 <- function(v) format(round(v), big.mark = ",", scientific = FALSE, trim = TRUE)
		.dw_warn("POP_SCENARIOS_DIFFER", fn, sprintf("The UN's file of scenarios and the warehouse do not have the same medium projection for %s.",
		         paste(sprintf("%s (%d: file %s, warehouse %s: %s%s, %+.1f%%)", m$ISO3_code, as.integer(m$Time), n1(m$file), n1(m$here),
		                       ifelse(m$file > m$here, "+", "-"), n1(abs(m$file - m$here)), 100 * (m$file / m$here - 1)), collapse = "; ")),
		         "The medium scenario comes from the warehouse and the others from the UN's own file, and one can be older than the other.",
		         "Compare the scenarios of these countries with care; the figures are returned as published.")
	}
	w <- w[w$Variant != "Medium", , drop = FALSE]
	do.call(rbind, Map(function(s, col) data.frame(
		REF_AREA = w$ISO3_code, SEX = rep(s, nrow(w)), AGE = rep("_T", nrow(w)), TIME_PERIOD = as.integer(w$Time),
		OBS_VALUE = persons(w[[col]]), UNIT_MULTIPLIER = rep(3L, nrow(w)), OBS_STATUS = rep("PR", nrow(w)),
		TYPE = rep("projection", nrow(w)), SCENARIO = names(.dw_pop_scenarios)[match(w$Variant, .dw_pop_scenarios)]
	), c("_T", "F", "M"), c("PopTotal", "PopFemale", "PopMale")))[c(names(like))]
}

# Add single ages up to the ranges asked for, and compare them with the total.
.dw_pop_sum <- function(fn, x, ages, total, countries) {
	n <- suppressWarnings(as.integer(sub("^Y(_GE)?", "", x$AGE)))
	x <- x[!is.na(n), , drop = FALSE]; n <- n[!is.na(n)]
	id <- paste(x$REF_AREA, x$TIME_PERIOD, x$SEX, sep = "|")
	first <- x[!duplicated(id), , drop = FALSE]; ids <- id[!duplicated(id)]
	add <- function(from, to) {
		w <- n >= from & n <= to
		s <- rowsum(x$OBS_VALUE[w], id[w]); k <- rowsum(rep(1L, sum(w)), id[w])
		list(sum = s[match(ids, rownames(s)), 1], n = k[match(ids, rownames(k)), 1])
	}
	out <- do.call(rbind, lapply(names(ages), function(a) {
		r <- ages[[a]]; s <- add(r[1], r[2])
		short <- is.na(s$n) | s$n != r[2] - r[1] + 1L
		if (any(short)) {
			stop(sprintf("[cso_toolkit.%s] Single ages are missing for %s in %d, so %s cannot be added up.\n  Fix: fetch them again with `overwrite = TRUE`, or ask for another range.",
			             fn, paste(utils::head(unique(first$REF_AREA[short]), 5), collapse = ", "), first$TIME_PERIOD[1], a), call. = FALSE)
		}
		o <- first; o$AGE <- a; o$OBS_VALUE <- unname(s$sum); o
	}))
	all <- add(0L, 100L)$sum
	t <- total$OBS_VALUE[match(paste(first$REF_AREA, first$TIME_PERIOD), paste(total$REF_AREA, total$TIME_PERIOD))]
	# Each of the 101 ages and the total is rounded to one person, so rounding
	# alone explains up to 51. More than that is a real difference.
	far <- first$SEX == "_T" & !is.na(t) & abs(all - t) > 51
	if (!is.null(countries)) far <- far & first$REF_AREA %in% countries
	if (any(far)) {
		n1 <- function(v) format(round(v), big.mark = ",", scientific = FALSE, trim = TRUE)
		.dw_warn("POP_AGES_DIFFER", fn, sprintf("In %d the single ages do not add up to the total for %s.", first$TIME_PERIOD[1],
		         paste(sprintf("%s (ages %s, total %s: %s%s, %+.1f%%)", first$REF_AREA[far], n1(all[far]), n1(t[far]),
		                       ifelse(all[far] > t[far], "+", "-"), n1(abs(all[far] - t[far])),
		                       100 * (all[far] / t[far] - 1)), collapse = "; ")),
		         "The warehouse publishes ages and totals in two datasets, and one can be older than the other.",
		         "Check these countries before using figures by age; the figures are returned as published.")
	}
	out
}

.dw_pop_wb <- function(year, indicator, countries, overwrite, fetch_key, v, d) {
	# Resolve via the frozen API fetches.
	raw <- dw_api_fetch(
		api       = "wb",
		fetch_key = fetch_key,
		overwrite = overwrite,
		indicator = indicator,
		verbose   = v,
		debug     = d
	)

	# The wbstats response shape (post-2021):
	#   columns include `iso3c`, `country`, `date`, `value`,
	#   `unit`, `obs_status`, `indicator_id`.
	# Some older `wbstats` returns `iso2c` only; guard for both.
	col_iso  <- intersect(c("iso3c", "iso2c"), names(raw))[1]
	col_date <- intersect(c("date", "TIME_PERIOD"), names(raw))[1]
	col_val  <- intersect(c("value", "OBS_VALUE", indicator), names(raw))[1]
	if (any(is.na(c(col_iso, col_date, col_val)))) {
		stop(sprintf(
			"[cso_toolkit.dw_pop] Unexpected wbstats response shape: missing one of (iso, date, value) columns.\n  Got columns: %s\n  Fix: re-run with `overwrite = TRUE` to fetch it again, or open the frozen file.",
			paste(names(raw), collapse = ", ")
		), call. = FALSE)
	}

	# A year or value that is not a number becomes NA and its row is
	# dropped below, as in Python; the coercion warning would only repeat
	# that, without the envelope.
	tidy <- dplyr::tibble(
		REF_AREA    = raw[[col_iso]],
		TIME_PERIOD = suppressWarnings(as.integer(raw[[col_date]])),
		OBS_VALUE   = suppressWarnings(as.numeric(raw[[col_val]]))
	)
	# Drop rows missing the key triplet; WB sometimes returns sparse
	# obs (e.g. regional aggregates with NA for some years). A blank
	# country code reads back from the frozen CSV as "", not NA: it is
	# missing too (Python reads it as missing and drops the row).
	tidy$REF_AREA[!is.na(tidy$REF_AREA) & !nzchar(tidy$REF_AREA)] <- NA
	tidy <- tidy[stats::complete.cases(tidy), , drop = FALSE]

	# Country filter
	if (!is.null(countries)) {
		tidy <- tidy[tidy$REF_AREA %in% countries, , drop = FALSE]
	}

	# Year filter (or latest-per-country fallback)
	if (!is.null(year)) {
		tidy <- tidy[tidy$TIME_PERIOD %in% as.integer(year), , drop = FALSE]
	} else {
		# Latest year per country
		tidy <- tidy[order(tidy$REF_AREA, -tidy$TIME_PERIOD), , drop = FALSE]
		tidy <- tidy[!duplicated(tidy$REF_AREA), , drop = FALSE]
	}

	# Stable sort: country, year ascending
	tidy <- tidy[order(tidy$REF_AREA, tidy$TIME_PERIOD), , drop = FALSE]
	rownames(tidy) <- NULL
	tidy
}
