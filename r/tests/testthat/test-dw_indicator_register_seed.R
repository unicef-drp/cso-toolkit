# dw_indicator_register_seed() (#500): a sector's deep dives seeded from a
# reference. The tests run on a copy of the fixture register,
# fixtures/indicator_register_seed/ (from conformance/fixtures/): a schema
# whose deep-dive fields of each type are compared with the reference rdm
# (one with the codelist instead), two sector masters, aa and bb, one deep
# dive already written (AA_KEPT), and in reference/ a codelist and an RDM
# extract. Each test edits its own copy.
#
# What seeding aa from rdm gives: AA_FULL written with its 8 values, AA_PART
# with 3 (its definition is cut short, so it is a comment), AA_EMPTY skipped
# (rdm has nothing to copy for it), AA_KEPT kept (its deep dive exists),
# AA_NONE skipped (rdm does not have it); bb is not touched.

SEED_FIELDS <- c("metadata.definition", "metadata.numerator", "metadata.reviewed_on", "rbm.sdg_target",
                 "rbm.sp_indicator", "rbm.indicator_type", "rbm.baseline_year", "flags.is_sdg")

# A copy of the fixture register, removed when the test ends
local_seed_register <- function(.frame = parent.frame()) {
	d <- withr::local_tempdir(.local_envir = .frame)
	file.copy(list.files(fixture_path("indicator_register_seed"), full.names = TRUE), d, recursive = TRUE)
	d
}
put_text <- function(d, rel, lines) {
	p <- file.path(d, rel)
	dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
	writeBin(charToRaw(paste0(paste(enc2utf8(lines), collapse = "\n"), "\n")), p)
}
get_text <- function(d, rel) readLines(file.path(d, rel), encoding = "UTF-8", warn = FALSE)
get_bytes <- function(d, rel) readBin(file.path(d, rel), "raw", file.size(file.path(d, rel)))
# Replace a text that is in a file once
sub_text <- function(d, rel, from, to) {
	x <- paste(get_text(d, rel), collapse = "\n")
	n <- lengths(regmatches(x, gregexpr(from, x, fixed = TRUE)))
	if (n != 1L) stop("sub_text(): ", rel, " has `", from, "` ", n, " times", call. = FALSE)
	put_text(d, rel, sub(from, to, x, fixed = TRUE))
}
seed <- function(d, sector = "aa", ...) dw_indicator_register_seed(sector, d, date = "2026-12-21", verbose = FALSE, ...)
check <- function(d) suppressWarnings(dw_indicator_register(d, verbose = FALSE))
status_of <- function(s) stats::setNames(s$files$status, s$files$indicator)

HEADER <- function(code, name) c(
	"# yaml-language-server: $schema=../../generated/register.schema.json",
	sprintf("# The deep dive of %s (%s): how it is", code, name))

test_that("a seed writes a deep dive for each code the reference has, and only those", {
	d <- local_seed_register()
	kept_before <- get_bytes(d, "register/aa/AA_KEPT.yml")
	s <- seed(d)
	expect_identical(status_of(s), c(AA_FULL = "written", AA_PART = "written", AA_EMPTY = "skipped",
	                                 AA_KEPT = "kept", AA_NONE = "skipped"))
	expect_identical(s$files$values, c(8L, 3L, 0L, 0L, 0L))
	expect_identical(s$files$file, sprintf("register/aa/%s.yml", s$files$indicator))
	expect_identical(s$files$why, c(NA, NA, "the reference rdm has no value to copy for it",
	                                "the deep dive exists; overwrite = TRUE replaces it",
	                                "the reference rdm does not have it"))
	expect_identical(s$written, c("register/aa/AA_FULL.yml", "register/aa/AA_PART.yml"))
	expect_identical(normalizePath(s$dir), normalizePath(d))
	expect_identical(sort(list.files(file.path(d, "register", "aa"))), c("AA_FULL.yml", "AA_KEPT.yml", "AA_PART.yml"))
	expect_identical(get_bytes(d, "register/aa/AA_KEPT.yml"), kept_before)
	# Another sector is not touched
	expect_false(dir.exists(file.path(d, "register", "bb")))
	# One row per field for each code the reference has; none for AA_NONE
	expect_identical(unique(s$values$indicator), c("AA_FULL", "AA_PART", "AA_EMPTY", "AA_KEPT"))
	expect_identical(s$values$field[s$values$indicator == "AA_FULL"], SEED_FIELDS)
	expect_identical(sum(s$values$copied), 11L)
	expect_identical(unique(s$values$reference), paste0("rdm.", c("definition", "numerator", "reviewed_on", "sdg_target",
	                                                               "sp_indicator", "indicator_type", "baseline_year", "is_sdg")))
	not <- s$values$why[!s$values$copied]
	expect_length(not, 21L)
	expect_identical(sum(not == "not set in the reference"), 18L)
	expect_identical(sum(not == "cut short in the reference (it ends in \"...\")"), 1L)
	expect_identical(sum(not == "the deep dive exists; overwrite = TRUE replaces it"), 2L)
	expect_true(all(is.na(s$values$why[s$values$copied])))
})

test_that("the values are the reference's as written, and read back the same", {
	d <- local_seed_register()
	seed(d)
	x <- get_text(d, "register/aa/AA_FULL.yml")
	body <- x[!startsWith(x, "#")]
	expect_identical(body, c(
		"metadata:",
		"  definition: \"Share of children aged 0\u20134 with a \\\"registered\\\" birth (C:\\\\records), \u2265 1 visit.\"",
		"  numerator: \"Children with a registered birth\\nin the example register\"",
		"  reviewed_on: \"2026-11-30\"",
		"rbm:",
		"  sdg_target: \"16.9.1; 17.19.2\"",
		"  sp_indicator: \"1.10\"",
		"  indicator_type: \"Outcome\"",
		"  baseline_year: 2015",
		"flags:",
		"  is_sdg: true"))
	# UTF-8 bytes, LF line ends, one at the end
	b <- get_bytes(d, "register/aa/AA_FULL.yml")
	expect_false(any(b == as.raw(13L)))
	expect_identical(b[length(b)], as.raw(10L))
	expect_true(validUTF8(rawToChar(b)))
	# The register reads each value back as the reference holds it
	reg <- check(d)$register
	i <- which(reg$indicator == "AA_FULL")
	expect_identical(reg$metadata.definition[i], "Share of children aged 0\u20134 with a \"registered\" birth (C:\\records), \u2265 1 visit.")
	expect_identical(reg$metadata.numerator[i], "Children with a registered birth\nin the example register")
	expect_identical(reg$metadata.reviewed_on[i], "2026-11-30")
	expect_identical(reg$rbm.sdg_target[i], "16.9.1; 17.19.2")
	expect_identical(reg$rbm.sp_indicator[i], "1.10")
	expect_identical(reg$rbm.baseline_year[i], 2015L)
	expect_identical(reg$flags.is_sdg[i], TRUE)
	# "Yes" stays a text in a text field; 0 is false in a logical one
	j <- which(reg$indicator == "AA_PART")
	expect_identical(reg$rbm.sp_indicator[j], "Yes")
	expect_identical(reg$flags.is_sdg[j], FALSE)
})

test_that("after a seed, the downstream check finds no difference on a value copied", {
	d <- local_seed_register()
	before <- check(d)
	s <- seed(d)
	after <- check(d)
	copied <- paste(s$values$indicator, s$values$field)[s$values$copied]
	expect_length(copied, 11L)
	# Each value copied had a difference before; none has one after
	expect_true(all(copied %in% paste(before$differences$INDICATOR, before$differences$FIELD)))
	expect_false(any(copied %in% paste(after$differences$INDICATOR, after$differences$FIELD)))
	expect_false(any(copied %in% paste(after$findings$indicator, after$findings$field)[after$findings$kind == "downstream"]))
	expect_identical(before$counts[["downstream"]], 17L)
	expect_identical(after$counts[["downstream"]], 6L)
	# What is left: a field compared with another reference, the kept deep
	# dive, the cut definition, and the sector not seeded
	expect_identical(paste(after$differences$INDICATOR, after$differences$FIELD, after$differences$TARGET, after$differences$DIFFERENCE),
	                 c("AA_FULL metadata.custodian codelist target only", "AA_KEPT metadata.definition rdm differs",
	                   "AA_KEPT flags.is_sdg rdm target only", "AA_PART metadata.definition rdm target only",
	                   "BB_ONE metadata.definition rdm target only"))
	# A value outside the field's values is copied as it is, and the register says so
	av <- after$findings[after$findings$kind == "allowed_values", ]
	expect_identical(paste(av$indicator, av$field), "AA_PART rbm.indicator_type")
	# The register reads every seeded file without a register_files finding
	expect_identical(after$counts[["register_files"]], 0L)
})

test_that("a text cut short is not copied, and a comment says where it goes", {
	d <- local_seed_register()
	s <- seed(d)
	x <- get_text(d, "register/aa/AA_PART.yml")
	expect_identical(x[1:2], HEADER("AA_PART", "Example indicator, some values"))
	expect_identical(x[!startsWith(x, "# ")], c(
		"metadata:",
		"  # definition: the reference's text (rdm.definition) is cut short: it ends",
		"  # in \"...\", so it was not copied. Set it here from the full text.",
		"rbm:",
		"  sp_indicator: \"Yes\"",
		"  indicator_type: \"Result\"",
		"flags:",
		"  is_sdg: false"))
	w <- s$values[s$values$indicator == "AA_PART" & s$values$field == "metadata.definition", ]
	expect_false(w$copied)
	expect_identical(w$value, "Share of the example population with the example...")
	# An ellipsis character is cut short too
	d2 <- local_seed_register()
	sub_text(d2, "reference/rdm_indicators.yml", "with the example...", "with the example\u2026")
	s2 <- seed(d2)
	w2 <- s2$values[s2$values$indicator == "AA_PART" & s2$values$field == "metadata.definition", ]
	expect_identical(w2$why, "cut short in the reference (it ends in \"\u2026\")")
	expect_true(any(grepl("it ends", get_text(d2, "register/aa/AA_PART.yml"), fixed = TRUE)))
	# A code whose only value is cut short gets no file
	d3 <- local_seed_register()
	sub_text(d3, "reference/rdm_indicators.yml", "    sp_indicator: Yes\n    indicator_type: Result\n    is_sdg: 0\n", "")
	s3 <- seed(d3)
	expect_identical(status_of(s3)[["AA_PART"]], "skipped")
	expect_false(file.exists(file.path(d3, "register", "aa", "AA_PART.yml")))
})

test_that("the header says what the file is, when and from where it was seeded, and who keeps it", {
	d <- local_seed_register()
	seed(d)
	x <- get_text(d, "register/aa/AA_FULL.yml")
	head <- x[startsWith(x, "#")]
	expect_identical(head, c(
		"# yaml-language-server: $schema=../../generated/register.schema.json",
		"# The deep dive of AA_FULL (Example indicator, every value): how it is",
		"# described, and how it reports on results.",
		"# Seeded on 2026-12-21 by dw_indicator_register_seed() from the reference rdm",
		"# (reference/rdm_indicators.yml), its record for AA_FULL: each value below is",
		"# the reference's, copied as it is.",
		"# The sector's owners keep this file from here on: a value changed here and",
		"# not yet in the reference shows in generated/downstream_differences.csv,",
		"# from which the published copy is brought up to date."))
	expect_true(all(nchar(head[-1]) <= 78L))
	# date takes a Date too
	d2 <- local_seed_register()
	dw_indicator_register_seed("aa", d2, date = as.Date("2027-01-05"), verbose = FALSE)
	expect_true(any(startsWith(get_text(d2, "register/aa/AA_FULL.yml"), "# Seeded on 2027-01-05 by")))
	# A code with no name in its master: the header leaves it out
	d3 <- local_seed_register()
	sub_text(d3, "register/aa.yml", "    name: \"Example indicator, every value\"\n", "")
	seed(d3)
	expect_identical(get_text(d3, "register/aa/AA_FULL.yml")[2],
	                 "# The deep dive of AA_FULL: how it is described, and how it reports on")
})

test_that("the same register, reference and date give the same bytes", {
	a <- local_seed_register()
	b <- local_seed_register()
	seed(a)
	seed(b)
	for (f in c("AA_FULL.yml", "AA_PART.yml")) {
		expect_identical(get_bytes(a, file.path("register", "aa", f)), get_bytes(b, file.path("register", "aa", f)))
	}
})

test_that("a deep dive that exists is kept, unless overwrite = TRUE replaces it", {
	d <- local_seed_register()
	seed(d)
	full <- get_bytes(d, "register/aa/AA_FULL.yml")
	# A second seed keeps every deep dive, the ones it wrote included
	again <- seed(d)
	expect_identical(status_of(again), c(AA_FULL = "kept", AA_PART = "kept", AA_EMPTY = "skipped",
	                                     AA_KEPT = "kept", AA_NONE = "skipped"))
	expect_identical(again$written, character(0))
	expect_identical(sum(again$values$copied), 0L)
	# The owners edit a seeded file: a second seed keeps their edit
	sub_text(d, "register/aa/AA_FULL.yml", "  sp_indicator: \"1.10\"", "  sp_indicator: \"1.11\"")
	edited <- get_bytes(d, "register/aa/AA_FULL.yml")
	seed(d)
	expect_identical(get_bytes(d, "register/aa/AA_FULL.yml"), edited)
	# overwrite = TRUE replaces a file that differs and leaves one with the same bytes
	o <- seed(d, overwrite = TRUE)
	expect_identical(status_of(o), c(AA_FULL = "overwritten", AA_PART = "unchanged", AA_EMPTY = "skipped",
	                                 AA_KEPT = "overwritten", AA_NONE = "skipped"))
	expect_identical(o$written, c("register/aa/AA_FULL.yml", "register/aa/AA_KEPT.yml"))
	expect_identical(get_bytes(d, "register/aa/AA_FULL.yml"), full)
	expect_identical(o$files$values[o$files$indicator == "AA_KEPT"], 2L)
	# The owners' definition is replaced by the reference's
	expect_true(any(get_text(d, "register/aa/AA_KEPT.yml") == "  definition: \"The reference's definition.\""))
	expect_false(any(grepl("owners' own", get_text(d, "register/aa/AA_KEPT.yml"), fixed = TRUE)))
})

test_that("only the fields compared with the reference named are seeded, never a master's", {
	d <- local_seed_register()
	s <- seed(d, reference = "codelist")
	expect_identical(unique(s$values$field), "metadata.custodian")
	expect_identical(unique(s$values$reference), "codelist.CUSTODIAN")
	expect_identical(status_of(s), c(AA_FULL = "written", AA_PART = "skipped", AA_EMPTY = "skipped",
	                                 AA_KEPT = "kept", AA_NONE = "skipped"))
	x <- get_text(d, "register/aa/AA_FULL.yml")
	expect_identical(x[!startsWith(x, "#")], c("metadata:", "  custodian: \"Example custodian\""))
	expect_match(paste(sub("^# ", "", x), collapse = " "), "from the reference codelist (reference/codelist.csv)", fixed = TRUE)
	# rdm's aggregation_method is compared with a master field: never written
	d2 <- local_seed_register()
	seed(d2)
	expect_false(any(grepl("aggregation", get_text(d2, "register/aa/AA_FULL.yml"), fixed = TRUE)))
	# A field compared with two references takes the column of the one named
	d3 <- local_seed_register()
	sub_text(d3, "register/_schema.yml", "compare: codelist.CUSTODIAN}", "compare: [codelist.CUSTODIAN, rdm.name]}")
	s3 <- seed(d3)
	cu <- s3$values[s3$values$indicator == "AA_FULL" & s3$values$field == "metadata.custodian", ]
	expect_identical(cu$reference, "rdm.name")
	expect_true(any(get_text(d3, "register/aa/AA_FULL.yml") == "  custodian: \"Example indicator, every value\""))
})

test_that("the deep-dive folder is made when the sector has none", {
	d <- local_seed_register()
	s <- seed(d, "bb")
	expect_identical(status_of(s), c(BB_ONE = "written"))
	x <- get_text(d, "register/bb/BB_ONE.yml")
	expect_identical(x[!startsWith(x, "#")], c("metadata:", "  definition: \"Definition of example indicator B one.\""))
	expect_identical(check(d)$counts[["downstream"]], 16L)
})

test_that("a value that does not read as its field's type stops the seed, and nothing is written", {
	d <- local_seed_register()
	sub_text(d, "reference/rdm_indicators.yml", "    is_sdg: 0\n", "    is_sdg: maybe\n")
	sub_text(d, "reference/rdm_indicators.yml", "    baseline_year: 2015\n", "    baseline_year: 2015/16\n")
	sub_text(d, "reference/rdm_indicators.yml", "    reviewed_on: '2026-11-30'\n", "    reviewed_on: 30/11/2026\n")
	e <- tryCatch(seed(d), error = identity)
	expect_s3_class(e, "error")
	expect_envelope(e, "dw_indicator_register_seed")
	m <- conditionMessage(e)
	expect_match(m, "3 value(s) of the reference rdm do not read as their field's type, so no deep dive was written:", fixed = TRUE)
	expect_match(m, "AA_FULL: `metadata.reviewed_on` (rdm.reviewed_on) is \"30/11/2026\", which is not a date written YYYY-MM-DD", fixed = TRUE)
	expect_match(m, "AA_FULL: `rbm.baseline_year` (rdm.baseline_year) is \"2015/16\", which is not a whole number", fixed = TRUE)
	expect_match(m, "AA_PART: `flags.is_sdg` (rdm.is_sdg) is \"maybe\", which does not read as true or false", fixed = TRUE)
	expect_identical(sort(list.files(file.path(d, "register", "aa"))), "AA_KEPT.yml")
	# A deep dive kept is not copied into, so its values are not checked
	d2 <- local_seed_register()
	sub_text(d2, "reference/rdm_indicators.yml", "    is_sdg: false\n", "    is_sdg: maybe\n")
	expect_identical(status_of(seed(d2))[["AA_KEPT"]], "kept")
})

test_that("a code the register cannot give a file is skipped", {
	d <- local_seed_register()
	# AA_PART in a second master too; Aa_full beside AA_FULL; a code with a dot
	put_text(d, "register/cc.yml", c("indicators:", "  AA_PART: {name: \"Twice\", status: active}"))
	sub_text(d, "register/aa.yml", "  AA_NONE:\n", "  Aa_full: {name: \"Case\", status: active}\n  AA.DOT: {name: \"Dot\", status: active}\n  AA_NONE:\n")
	s <- seed(d)
	why <- stats::setNames(s$files$why, s$files$indicator)
	expect_identical(status_of(s)[c("AA_FULL", "AA_PART", "Aa_full", "AA.DOT")],
	                 c(AA_FULL = "skipped", AA_PART = "skipped", Aa_full = "skipped", AA.DOT = "skipped"))
	expect_identical(why[["AA_PART"]], "it is in more than one sector master, so it is not registered")
	expect_identical(why[["AA_FULL"]], "it differs from Aa_full only by case, so on Windows their deep dives would be one file")
	expect_identical(why[["AA.DOT"]], "it is not a valid code, so it cannot name its deep-dive file")
	expect_false(any(c("AA_FULL", "AA_PART") %in% s$values$indicator))
	expect_false(file.exists(file.path(d, "register", "aa", "AA_FULL.yml")))
})

test_that("a sector with no master, or one that does not parse, is an error", {
	d <- local_seed_register()
	e <- tryCatch(seed(d, "zz"), error = identity)
	expect_envelope(e, "dw_indicator_register_seed")
	expect_match(conditionMessage(e), "There is no sector master register/zz.yml; the masters are aa, bb.", fixed = TRUE)
	put_text(d, "register/aa.yml", c("indicators:", "  AA_FULL: {name: [unclosed"))
	e <- tryCatch(seed(d), error = identity)
	expect_envelope(e, "dw_indicator_register_seed")
	expect_match(conditionMessage(e), "register/aa.yml cannot be read, so its codes are not known: it does not parse (line ", fixed = TRUE)
	put_text(d, "register/aa.yml", "- just a list")
	expect_match(conditionMessage(tryCatch(seed(d), error = identity)),
	             "register/aa.yml cannot be read, so its codes are not known: it is not a map of keys", fixed = TRUE)
	expect_false(dir.exists(file.path(d, "register", "bb")))
})

test_that("a reference the schema does not have, or that no deep-dive field is compared with, is an error", {
	d <- local_seed_register()
	e <- tryCatch(seed(d, reference = "pending"), error = identity)
	expect_envelope(e, "dw_indicator_register_seed")
	expect_match(conditionMessage(e), "register/_schema.yml has no reference `pending`; its references are codelist, rdm.", fixed = TRUE)
	sub_text(d, "register/_schema.yml", ", compare: codelist.CUSTODIAN}", "}")
	e <- tryCatch(seed(d, reference = "codelist"), error = identity)
	expect_envelope(e, "dw_indicator_register_seed")
	expect_match(conditionMessage(e), "No deep-dive field is compared with the reference `codelist`", fixed = TRUE)
	# A broken schema stops as dw_indicator_register() reports it
	sub_text(d, "register/_schema.yml", "compare: rdm.numerator}", "compare: rdm.no_such_column}")
	e <- tryCatch(seed(d), error = identity)
	expect_match(conditionMessage(e), "[cso_toolkit.dw_indicator_register_seed] The register's schema is broken", fixed = TRUE)
	expect_false(file.exists(file.path(d, "register", "aa", "AA_FULL.yml")))
})

test_that("a reference that is not UTF-8 text stops the seed before it writes anything (#503)", {
	d <- local_seed_register()
	# One Latin-1 byte (o-circumflex) at the end of the codelist's line 3, as a spreadsheet may save it
	b <- get_bytes(d, "reference/codelist.csv")
	at <- which(b == as.raw(0x0a))[3] - 1L
	writeBin(c(b[seq_len(at)], as.raw(0xF4), b[(at + 1L):length(b)]), file.path(d, "reference", "codelist.csv"))
	before <- sort(list.files(d, recursive = TRUE, all.files = TRUE))
	e <- tryCatch(seed(d), error = identity)
	expect_s3_class(e, "error")
	expect_match(conditionMessage(e), "[cso_toolkit.dw_indicator_register_seed] The register's schema is broken", fixed = TRUE)
	expect_match(conditionMessage(e),
	             "references: `codelist` (reference/codelist.csv): it is not UTF-8 text (line 3); save it as UTF-8",
	             fixed = TRUE)
	expect_identical(sort(list.files(d, recursive = TRUE, all.files = TRUE)), before)
})

test_that("arguments are checked, and a folder with no register/ is an error", {
	d <- local_seed_register()
	f <- function(...) tryCatch(dw_indicator_register_seed(..., verbose = FALSE), error = identity)
	for (e in list(f(dir = d), f(NA_character_, d), f(c("aa", "bb"), d), f("", d), f(1, d))) {
		expect_envelope(e, "dw_indicator_register_seed")
		expect_match(conditionMessage(e), "`sector` must be one sector", fixed = TRUE)
	}
	for (e in list(f("aa", d, reference = NA_character_), f("aa", d, reference = c("rdm", "codelist")))) {
		expect_match(conditionMessage(e), "`reference` must be one reference's name", fixed = TRUE)
	}
	for (e in list(f("aa", d, overwrite = NA), f("aa", d, overwrite = "yes"), f("aa", d, overwrite = c(TRUE, FALSE)))) {
		expect_envelope(e, "dw_indicator_register_seed")
		expect_match(conditionMessage(e), "`overwrite` must be TRUE or FALSE", fixed = TRUE)
	}
	for (e in list(f("aa", d, date = "2026-02-30"), f("aa", d, date = "21/12/2026"), f("aa", d, date = as.Date(NA)),
	               f("aa", d, date = 20261221))) {
		expect_envelope(e, "dw_indicator_register_seed")
		expect_match(conditionMessage(e), "`date` must be one day", fixed = TRUE)
	}
	expect_match(conditionMessage(f("aa", c(d, d))), "`dir` must be one folder path", fixed = TRUE)
	e <- f("aa", withr::local_tempdir())
	expect_envelope(e, "dw_indicator_register_seed")
	expect_match(conditionMessage(e), "There is no register/ folder in ", fixed = TRUE)
	expect_false(file.exists(file.path(d, "register", "aa", "AA_FULL.yml")))
})

test_that("dir defaults to the register next to the profile's run plan", {
	d <- local_seed_register()
	g <- c("projectFolder", "dw_run_plan", "dwMetaData")
	genv <- globalenv()
	old <- lapply(g, function(k) if (exists(k, envir = genv, inherits = FALSE)) list(get(k, envir = genv)))
	names(old) <- g
	withr::defer(for (k in g) {
		if (exists(k, envir = genv, inherits = FALSE)) rm(list = k, envir = genv)
		if (!is.null(old[[k]])) assign(k, old[[k]][[1]], envir = genv)
	})
	for (k in g) if (exists(k, envir = genv, inherits = FALSE)) rm(list = k, envir = genv)
	assign("projectFolder", dirname(d), envir = genv)
	assign("dw_run_plan", file.path(basename(d), "run_plan.yml"), envir = genv)
	s <- dw_indicator_register_seed("aa", date = "2026-12-21", verbose = FALSE)
	expect_identical(normalizePath(s$dir), normalizePath(d))
	expect_true(file.exists(file.path(d, "register", "aa", "AA_FULL.yml")))
})

test_that("verbose shows a summary, debug the detail; both off by verbose = FALSE", {
	d <- local_seed_register()
	m <- testthat::capture_messages(dw_indicator_register_seed("aa", d, date = "2026-12-21", verbose = TRUE))
	expect_length(m, 1L)
	expect_match(m, "[cso_toolkit.dw_indicator_register_seed] register/aa/ from the reference rdm (reference/rdm_indicators.yml), 8 field(s), 5 code(s): 2 written, 1 kept, 2 skipped; 11 value(s) written.", fixed = TRUE)
	expect_match(m, "not copied: 1 cut short in the reference, 18 not set in the reference", fixed = TRUE)
	expect_match(m, "kept: a deep dive that exists is the owners'; overwrite = TRUE replaces it.", fixed = TRUE)
	expect_match(m, "Next: dw_indicator_register(write = TRUE) checks the register and rebuilds generated/.", fixed = TRUE)
	m <- testthat::capture_messages(dw_indicator_register_seed("aa", d, overwrite = TRUE, date = "2026-12-21", debug = TRUE))
	expect_length(m, 2L)
	expect_match(m[1], "[cso_toolkit.dw_indicator_register_seed:debug] metadata folder: ", fixed = TRUE)
	expect_match(m[1], "reference rdm: reference/rdm_indicators.yml, 5 record(s) | fields: metadata.definition, ", fixed = TRUE)
	expect_match(m[2], "5 code(s): 1 overwritten, 2 unchanged, 2 skipped; 2 value(s) written.", fixed = TRUE)
	expect_length(testthat::capture_messages(dw_indicator_register_seed("aa", d, date = "2026-12-21", verbose = FALSE)), 0L)
	withr::local_options(dw.verbose = FALSE)
	expect_length(testthat::capture_messages(dw_indicator_register_seed("aa", d, date = "2026-12-21")), 0L)
})

test_that("line breaks, control characters and the characters YAML folds or does not allow read back the same", {
	d <- local_seed_register()
	sub_text(d, "register/_schema.yml", "  rdm:      {file: reference/rdm_indicators.yml, key: code}",
	         "  rdm:      {file: reference/rdm_indicators.yml, key: code}\n  extra:    {file: reference/extra.csv, key: code}")
	put_text(d, "register/_schema.yml", c(get_text(d, "register/_schema.yml"),
	                                       "  metadata.note: {file: deep_dive, compare: extra.note}"))
	# C1 controls (U+0096 is an en dash read in the wrong encoding), DEL,
	# NEL, the line and paragraph separators, U+FFFE and U+FFFF, C0 controls
	odd <- paste0("a", intToUtf8(c(0x96, 0x85, 0x7F, 0x80, 0x9F, 0x2028, 0x2029, 0xFFFE, 0xFFFF, 0x01, 0x1B, 0x09)), "b\u00e9")
	put_text(d, "reference/extra.csv", c("code,note", paste0("AA_FULL,\"", odd, "\"")))
	s <- dw_indicator_register_seed("aa", d, reference = "extra", date = "2026-12-21", verbose = FALSE)
	expect_identical(status_of(s)[["AA_FULL"]], "written")
	x <- get_text(d, "register/aa/AA_FULL.yml")
	expect_identical(x[!startsWith(x, "#")], c("metadata:",
		"  note: \"a\\u0096\\u0085\\u007f\\u0080\\u009f\\u2028\\u2029\\ufffe\\uffff\\u0001\\u001b\\tb\u00e9\""))
	r <- check(d)
	expect_identical(r$register$metadata.note[r$register$indicator == "AA_FULL"], odd)
	expect_identical(r$counts[["register_files"]], 0L)
	expect_false(any(r$differences$INDICATOR == "AA_FULL" & r$differences$FIELD == "metadata.note"))
})

test_that("a path's name that YAML reads as null or a boolean is quoted, and reads back", {
	d <- local_seed_register()
	put_text(d, "register/_schema.yml", c(get_text(d, "register/_schema.yml"),
	                                       "  rbm.null: {file: deep_dive, compare: rdm.sp_indicator}",
	                                       "  on.y: {file: deep_dive, type: logical, compare: rdm.is_sdg}"))
	seed(d)
	x <- get_text(d, "register/aa/AA_FULL.yml")
	expect_true(all(c("  \"null\": \"1.10\"", "\"on\":", "  \"y\": true") %in% x))
	r <- check(d)
	i <- r$register$indicator == "AA_FULL"
	expect_identical(r$register$rbm.null[i], "1.10")
	expect_identical(r$register$on.y[i], TRUE)
	expect_identical(r$counts[["register_files"]], 0L)
	expect_false(any(r$differences$FIELD %in% c("rbm.null", "on.y") & r$differences$INDICATOR %in% c("AA_FULL", "AA_PART")))
})

test_that("a field compared with two columns of the reference is copied only when they agree", {
	d <- local_seed_register()
	sub_text(d, "register/_schema.yml", "compare: codelist.CUSTODIAN}", "compare: [rdm.custodian, rdm.custodian_also]}")
	sub_text(d, "reference/rdm_indicators.yml", "    aggregation_method: Weighted average\n",
	         "    aggregation_method: Weighted average\n    custodian: Example custodian\n    custodian_also: Example custodian\n")
	sub_text(d, "reference/rdm_indicators.yml", "    is_sdg: 0\n", "    is_sdg: 0\n    custodian: One\n    custodian_also: Two\n")
	sub_text(d, "reference/rdm_indicators.yml", "    definition: Definition of example indicator B one.",
	         "    definition: Definition of example indicator B one.\n    custodian: Only one")
	s <- rbind(seed(d)$values, seed(d, "bb")$values)
	cu <- s[s$field == "metadata.custodian", ]
	got <- stats::setNames(cu$copied, cu$indicator)
	expect_identical(got[c("AA_FULL", "AA_PART", "BB_ONE")], c(AA_FULL = TRUE, AA_PART = FALSE, BB_ONE = FALSE))
	expect_identical(unique(cu$reference), "rdm.custodian, rdm.custodian_also")
	why <- "the reference's columns rdm.custodian, rdm.custodian_also do not hold the same value"
	expect_identical(cu$why[cu$indicator == "AA_PART"], why)
	expect_identical(cu$value[cu$indicator == "AA_PART"], "One | Two")
	# One column set and the other empty: not the same value either
	expect_identical(cu$why[cu$indicator == "BB_ONE"], why)
	r <- check(d)
	expect_false(any(r$differences$INDICATOR == "AA_FULL" & r$differences$FIELD == "metadata.custodian"))
	expect_true(any(get_text(d, "register/aa/AA_FULL.yml") == "  custodian: \"Example custodian\""))
})

test_that("a deep dive's path that is a folder is skipped, with or without overwrite", {
	d <- local_seed_register()
	dir.create(file.path(d, "register", "aa", "AA_PART.yml"))
	for (ow in c(FALSE, TRUE)) {
		s <- seed(d, overwrite = ow)
		expect_identical(status_of(s)[["AA_PART"]], "skipped")
		expect_identical(s$files$why[s$files$indicator == "AA_PART"], "register/aa/AA_PART.yml is a folder, not a deep dive")
		expect_false("AA_PART" %in% s$values$indicator)
	}
	expect_true(dir.exists(file.path(d, "register", "aa", "AA_PART.yml")))
	expect_true(file.exists(file.path(d, "register", "aa", "AA_FULL.yml")))
})

test_that("a whole number too large for an integer field stops the seed, and says so", {
	d <- local_seed_register()
	sub_text(d, "reference/rdm_indicators.yml", "    baseline_year: 2015\n", "    baseline_year: 99999999999\n")
	e <- tryCatch(seed(d), error = identity)
	expect_envelope(e, "dw_indicator_register_seed")
	expect_match(conditionMessage(e), "AA_FULL: `rbm.baseline_year` (rdm.baseline_year) is \"99999999999\", which is a whole number too large for an integer field", fixed = TRUE)
	expect_false(file.exists(file.path(d, "register", "aa", "AA_FULL.yml")))
})

test_that("a seed writes the deep dives where the schema's layout puts them, the $schema line as deep as the file", {
	# A folder per sector: <sector>/register.yml and <sector>/indicators/<CODE>.yml
	d <- local_seed_register()
	move <- function(from, to) {
		dir.create(dirname(to), recursive = TRUE, showWarnings = FALSE)
		stopifnot(file.rename(from, to))
	}
	move(file.path(d, "register", "aa.yml"), file.path(d, "aa", "register.yml"))
	move(file.path(d, "register", "bb.yml"), file.path(d, "bb", "register.yml"))
	move(file.path(d, "register", "aa", "AA_KEPT.yml"), file.path(d, "aa", "indicators", "AA_KEPT.yml"))
	unlink(file.path(d, "register", "aa"), recursive = TRUE)
	put_text(d, "register/_schema.yml", c(get_text(d, "register/_schema.yml"), "layout:",
	                                      "  master: \"{sector}/register.yml\"", "  deep_dive: \"{sector}/indicators/{code}.yml\""))
	kept_before <- get_bytes(d, "aa/indicators/AA_KEPT.yml")
	m <- testthat::capture_messages(s <- dw_indicator_register_seed("aa", d, date = "2026-12-21", verbose = TRUE))
	expect_identical(status_of(s), c(AA_FULL = "written", AA_PART = "written", AA_EMPTY = "skipped",
	                                 AA_KEPT = "kept", AA_NONE = "skipped"))
	expect_identical(s$files$file[s$files$indicator == "AA_FULL"], "aa/indicators/AA_FULL.yml")
	expect_identical(s$written, c("aa/indicators/AA_FULL.yml", "aa/indicators/AA_PART.yml"))
	expect_true(file.exists(file.path(d, "aa", "indicators", "AA_FULL.yml")))
	expect_false(dir.exists(file.path(d, "register", "aa")))
	expect_identical(get_bytes(d, "aa/indicators/AA_KEPT.yml"), kept_before)
	expect_match(m[1], "aa/indicators/ from the reference rdm (reference/rdm_indicators.yml)", fixed = TRUE)
	x <- get_text(d, "aa/indicators/AA_FULL.yml")
	expect_identical(x[1:2], HEADER("AA_FULL", "Example indicator, every value"))
	# The check reads them there, and the copied fields match the reference
	r <- check(d)
	expect_identical(r$register$deep_dive[r$register$indicator %in% c("AA_FULL", "AA_PART", "AA_KEPT")],
	                 c("aa/indicators/AA_FULL.yml", "aa/indicators/AA_KEPT.yml", "aa/indicators/AA_PART.yml"))
	expect_false(any(r$differences$INDICATOR == "AA_FULL" & r$differences$FIELD %in% SEED_FIELDS))
	# A sector the layout has no master for
	expect_error(seed(d, "cc"), "There is no sector master cc/register.yml; the masters are aa, bb.", fixed = TRUE)

	# Deep dives one folder deep get one ../
	d1 <- local_seed_register()
	put_text(d1, "register/_schema.yml", c(get_text(d1, "register/_schema.yml"), "layout:", "  deep_dive: \"{sector}_dives/{code}.yml\""))
	s1 <- seed(d1)
	expect_identical(status_of(s1)[["AA_KEPT"]], "written")  # register/aa/AA_KEPT.yml is not where the layout looks
	expect_identical(get_text(d1, "aa_dives/AA_FULL.yml")[1], "# yaml-language-server: $schema=../generated/register.schema.json")
})

test_that("a seed finds a register in _system/, and its $schema line leads to the schema there", {
	d <- local_seed_register()
	dir.create(file.path(d, "_system"))
	stopifnot(file.rename(file.path(d, "register"), file.path(d, "_system", "register")))
	m <- testthat::capture_messages(s <- dw_indicator_register_seed("aa", d, date = "2026-12-21", verbose = TRUE))
	expect_identical(s$written, c("_system/register/aa/AA_FULL.yml", "_system/register/aa/AA_PART.yml"))
	expect_match(paste(m, collapse = ""), "rebuilds _system/generated/.", fixed = TRUE)
	x <- get_text(d, "_system/register/aa/AA_FULL.yml")
	expect_identical(x[1], "# yaml-language-server: $schema=../../generated/register.schema.json")
	expect_match(gsub("\n# ", " ", paste(x, collapse = "\n"), fixed = TRUE), "shows in _system/generated/downstream_differences.csv", fixed = TRUE)
	expect_error(dw_indicator_register_seed("aa", d, reference = "nope", verbose = FALSE),
	             "_system/register/_schema.yml has no reference `nope`", fixed = TRUE)
	# Deep dives outside _system/: the line goes up to the metadata folder, then into it
	put_text(d, "_system/register/_schema.yml", c(get_text(d, "_system/register/_schema.yml"), "layout:",
	                                              "  deep_dive: \"{sector}/indicators/{code}.yml\""))
	seed(d)
	x <- get_text(d, "aa/indicators/AA_FULL.yml")
	expect_identical(x[1], "# yaml-language-server: $schema=../../_system/generated/register.schema.json")
	dw_indicator_register(d, write = TRUE, verbose = FALSE) |> suppressWarnings()
	expect_true(file.exists(file.path(d, "aa", "indicators", "../../_system/generated/register.schema.json")))
	# No register at all
	unlink(file.path(d, "_system"), recursive = TRUE)
	expect_error(seed(d), "There is no register/ folder in .*, nor in its _system/ folder")
})
