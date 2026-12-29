# dw_indicator_register() and the seam dw_run() will use (#462, PR 3). The
# tests run on a copy of the shared fixture register,
# fixtures/indicator_register/ (from conformance/fixtures/): a schema, two
# sector masters (aa, with domains, and bb, without), four deep dives (one of
# them with no master entry), and a codelist, a pending list and an RDM
# extract in reference/. Each test edits its own copy.
#
# What the fixture gives, unedited, with no generated/ yet: 1 register_files
# finding (BB_GHOST), 3 required_fields (AA_NEW's name, AA_OLD's domain, bb's
# unit chief), 1 allowed_values (AA_TWO's "maybe"), 4 codelist (BB_ACT not in
# it, AA_NEW pending with no name, BB_TWO pending but now in it, ZZ_LOST only
# in the pending list), 4 downstream (3 differences and AA_ONE's cut
# definition) and 4 generated (none written).

KINDS <- c("register_files", "required_fields", "allowed_values", "codelist", "plan_register",
           "deposit", "after_export", "downstream", "script_scan", "generated")
TABLES <- c("indicator_register.csv", "metadata_completeness.csv", "downstream_differences.csv",
            "register.schema.json")

# A copy of the fixture register, removed when the test ends
local_register <- function(.frame = parent.frame()) {
	d <- withr::local_tempdir(.local_envir = .frame)
	file.copy(list.files(fixture_path("indicator_register"), full.names = TRUE), d, recursive = TRUE)
	d
}

# Write lines to a file in the register: UTF-8, LF
put_file <- function(d, rel, lines) {
	p <- file.path(d, rel)
	dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
	writeBin(charToRaw(paste0(paste(enc2utf8(lines), collapse = "\n"), "\n")), p)
}
read_file <- function(d, rel) {
	x <- readLines(file.path(d, rel), encoding = "UTF-8", warn = FALSE)
	x
}

# Replace one line of a register file (it must be there, once) by `to`
edit_file <- function(d, rel, from, to) {
	x <- read_file(d, rel)
	i <- which(x == from)
	if (length(i) != 1L) stop("edit_file(): ", rel, " has ", length(i), " lines `", from, "`", call. = FALSE)
	put_file(d, rel, append(x[-i], to, after = i - 1L))
}

# Replace a text that is in the schema once
sub_schema <- function(d, from, to) {
	rel <- "register/_schema.yml"
	x <- paste(read_file(d, rel), collapse = "\n")
	n <- lengths(regmatches(x, gregexpr(from, x, fixed = TRUE)))
	if (n != 1L) stop("sub_schema(): the schema has `", from, "` ", n, " times", call. = FALSE)
	put_file(d, rel, sub(from, to, x, fixed = TRUE))
}
# Add a field at the end of the schema (fields: is its last section), or drop one
add_field <- function(d, line) put_file(d, "register/_schema.yml", c(read_file(d, "register/_schema.yml"), line))
drop_field <- function(d, path) {
	x <- read_file(d, "register/_schema.yml")
	i <- which(startsWith(x, paste0("  ", path, ":")))
	stopifnot(length(i) == 1L)
	put_file(d, "register/_schema.yml", x[-i])
}

# Set a kind's enforcement in the schema
set_enforcement <- function(d, kind, value) {
	rel <- "register/_schema.yml"
	x <- read_file(d, rel)
	start <- which(x == "enforcement:")
	i <- grep(paste0("^  ", kind, ":"), x)
	i <- i[i > start][1]
	stopifnot(length(start) == 1L, !is.na(i))
	x[i] <- sprintf("  %s: %s", kind, value)
	put_file(d, rel, x)
}

reg_read <- function(d, ...) suppressWarnings(dw_indicator_register(d, verbose = FALSE, ...))
row_of <- function(x, code) x$register[x$register$indicator == code, , drop = FALSE]
kind_of <- function(x, k) x$findings[x$findings$kind == k, , drop = FALSE]
line_no <- function(d, rel, text) which(read_file(d, rel) == text)

# The warnings a call gives, and its value or the error it stops with
run_register <- function(d, ...) {
	w <- character(0)
	val <- withCallingHandlers(
		tryCatch(dw_indicator_register(d, verbose = FALSE, ...), dw_register_error = function(e) e),
		warning = function(cond) {
			w <<- c(w, conditionMessage(cond))
			invokeRestart("muffleWarning")
		})
	list(value = val, warnings = w)
}

test_that("the fixture gives the findings expected of each kind, and one warning per kind", {
	d <- local_register()
	r <- run_register(d)
	x <- r$value
	expect_identical(x$counts, c(register_files = 1L, required_fields = 3L, allowed_values = 1L, codelist = 4L,
	                             plan_register = 0L, deposit = 0L, after_export = 0L, downstream = 4L,
	                             script_scan = 0L, generated = 4L))
	expect_identical(nrow(x$findings), 17L)
	expect_true(all(x$findings$severity == "warn"))
	# Findings are listed by kind, in the schema's order of kinds
	expect_identical(unique(x$findings$kind), KINDS[x$counts > 0])

	expect_length(r$warnings, 6L)
	expect_true(all(startsWith(r$warnings, "[cso_toolkit.dw_indicator_register] ")))
	expect_match(r$warnings, "] REGISTER_FINDINGS: ", fixed = TRUE)
	expect_match(r$warnings, "\n  Why: ", fixed = TRUE)
	expect_match(r$warnings, "\n  Fix: ", fixed = TRUE)
	expect_match(r$warnings, "This kind warns. To make it stop, set `[a-z_]+: error` under `enforcement:`")
	expect_match(r$warnings[1], "1 register_files finding: ", fixed = TRUE)
	expect_match(r$warnings[4], "4 codelist findings: ", fixed = TRUE)

	expect_identical(x$register$indicator, c("AA_NEW", "AA_OLD", "AA_ONE", "AA_TWO", "BB_ACT", "BB_ONE", "BB_TWO"))
	expect_identical(x$register$sector, rep(c("aa", "bb"), c(4L, 3L)))
	expect_identical(x$register$source_file, rep(c("register/aa.yml", "register/bb.yml"), c(4L, 3L)))
	expect_identical(x$register$deep_dive,
	                 c(NA, NA, "register/aa/AA_ONE.yml", "register/aa/AA_TWO.yml", NA, "register/bb/BB_ONE.yml", NA))
	expect_equal(x$uses, data.frame(sector = "aa", indicator = "DM_POP_TOT"))
	expect_identical(x$written, character(0))
	expect_identical(x$dir, d)
})

test_that("defaults merge into each indicator, field by field; a ~ never erases a default", {
	d <- local_register()
	x <- reg_read(d)
	one <- row_of(x, "AA_ONE")
	two <- row_of(x, "AA_TWO")
	# AA_ONE writes `unit: {measure: ~}`: the default PCNT stays, and so does its sibling
	expect_identical(one$production.unit.measure, "PCNT")
	expect_identical(one$production.unit.multiplier, "0")
	# AA_ONE sets source.indicator only: the default source.name stays beside it
	expect_identical(one$production.source.name, "SURVEY")
	expect_identical(one$production.source.indicator, "012")
	# AA_ONE sets aggregation, which the defaults do not have
	expect_identical(one$production.aggregation.method, "Weighted average")
	# An indicator's own value wins
	expect_identical(two$production.output, "dw_aa_two.csv")
	expect_identical(one$production.output, "dw_aa.csv")
	expect_identical(unique(x$register$production.dataflow[x$register$sector == "aa"]), "UNICEF:AA(1.0)")
	# bb's defaults have no unit
	expect_true(all(is.na(x$register$production.unit.measure[x$register$sector == "bb"])))
	# utils::modifyList() would drop the default
	expect_null(utils::modifyList(list(measure = "PCNT"), list(measure = NULL))$measure)
	expect_identical(.dw_reg_merge(NULL, "PCNT"), "PCNT")
})

test_that("a ~ for a whole section, or for one sex of a label, keeps the defaults", {
	d <- local_register()
	edit_file(d, "register/aa.yml", "      name: SURVEY",
	          c("      name: SURVEY", "    label: {_T: Default label, F: Default female}"))
	edit_file(d, "register/aa.yml", "    replaced_by: AA_NEW", c("    replaced_by: AA_NEW", "    production: ~"))
	edit_file(d, "register/aa.yml", "    replaces: AA_OLD",
	          c("    replaces: AA_OLD", "    production: {label: {F: Own female, M: ~}}"))
	x <- reg_read(d)
	old <- row_of(x, "AA_OLD")
	expect_identical(old$production.output, "dw_aa.csv")
	expect_identical(old$production.unit.measure, "PCNT")
	expect_identical(old$production.label[[1]], c(`_T` = "Default label", F = "Default female"))
	# Merged sex by sex: _T from the default, F its own, M not set by either
	expect_identical(row_of(x, "AA_NEW")$production.label[[1]], c(`_T` = "Default label", F = "Own female"))
	# One label replaces the default map
	expect_identical(row_of(x, "AA_TWO")$production.label[[1]], "Indicator two")
	expect_identical(nrow(kind_of(x, "register_files")), 1L)
})

test_that("a field in the wrong file, or not in the schema, is reported with its line and not read", {
	d <- local_register()
	edit_file(d, "register/aa.yml", "      output: dw_aa_two.csv", c("      output: dw_aa_two.csv", "      colour: blue"))
	edit_file(d, "register/aa.yml", "    name: \"Example indicator two\"",
	          c("    name: \"Example indicator two\"", "    rbm: {sp_indicator: \"9.9\"}"))
	edit_file(d, "register/aa.yml", "defaults:", c("defaults:", "  owners: {unit_chief: \"<other handle>\"}"))
	edit_file(d, "register/bb.yml", "defaults:", c("status: active", "defaults:"))
	put_file(d, "register/aa/AA_TWO.yml", c("name: Not here", "rbm:", "  sp_indicator: 1.10"))
	x <- reg_read(d)
	f <- kind_of(x, "register_files")
	at <- function(field, file) f[f$field %in% field & f$file %in% file, , drop = FALSE]

	colour <- at("production.colour", "register/aa.yml")
	expect_identical(colour$indicator, "AA_TWO")
	expect_match(colour$message, "`production.colour` is not a field of the schema", fixed = TRUE)
	expect_identical(colour$line, line_no(d, "register/aa.yml", "      colour: blue"))

	rbm <- at("rbm.sp_indicator", "register/aa.yml")
	expect_match(rbm$message, "belongs in the deep dive, register/aa/AA_TWO.yml, not in the master", fixed = TRUE)
	expect_identical(rbm$line, line_no(d, "register/aa.yml", "    rbm: {sp_indicator: \"9.9\"}"))

	owner <- at("owners.unit_chief", "register/aa.yml")
	expect_match(owner$message, "is set once for the sector, at the top of register/aa.yml, not under `defaults:`", fixed = TRUE)

	status <- at("status", "register/bb.yml")
	expect_match(status$message, "is set for each indicator", fixed = TRUE)
	expect_identical(status$line, line_no(d, "register/bb.yml", "status: active"))

	name <- at("name", "register/aa/AA_TWO.yml")
	expect_match(name$message, "belongs in the sector master", fixed = TRUE)
	expect_identical(name$line, 1L)

	# None of them is read
	two <- row_of(x, "AA_TWO")
	expect_identical(two$rbm.sp_indicator, "1.10")
	expect_identical(two$name, "Example indicator two")
	expect_identical(two$owners.unit_chief, "<team handle>")
	expect_false("production.colour" %in% names(x$register))
})

test_that("a sector field is set once, at the top of the master, and holds for each of its indicators", {
	d <- local_register()
	x <- reg_read(d)
	expect_identical(unique(x$register$owners.database_manager), "<team handle>")
	expect_true(all(is.na(x$register$owners.unit_chief[x$register$sector == "bb"])))
	f <- kind_of(x, "required_fields")
	u <- f[f$field == "owners.unit_chief", , drop = FALSE]
	# One finding for the sector, not one per indicator
	expect_identical(nrow(u), 1L)
	expect_identical(u$sector, "bb")
	expect_true(is.na(u$indicator))
	expect_identical(u$line, 3L)
	expect_match(u$message, "is required, once for the sector, and is not set", fixed = TRUE)

	# Set in an indicator's entry: reported and not read
	edit_file(d, "register/bb.yml", "    name: \"Example indicator B one\"",
	          c("    name: \"Example indicator B one\"", "    owners: {unit_chief: \"<team handle>\"}"))
	x <- reg_read(d)
	f <- kind_of(x, "register_files")
	e <- f[f$indicator %in% "BB_ONE" & f$field %in% "owners.unit_chief", , drop = FALSE]
	expect_identical(nrow(e), 1L)
	expect_match(e$message, "is set once for the sector, at the top of register/bb.yml, not in an indicator's entry", fixed = TRUE)
	expect_true(is.na(row_of(x, "BB_ONE")$owners.unit_chief))
})

test_that("each value takes the schema's type, not the one YAML would give it", {
	d <- local_register()
	x <- reg_read(d)
	one <- row_of(x, "AA_ONE")
	two <- row_of(x, "AA_TWO")
	expect_identical(two$rbm.sp_indicator, "1.10")
	expect_identical(one$rbm.sp_indicator, "2.2")
	expect_identical(one$rbm.sdg_target, "5.3.1")
	# A text field keeps 012 as written; an integer field reads it as twelve
	expect_identical(one$production.source.indicator, "012")
	expect_identical(one$production.decimals, 12L)
	expect_identical(one$production.aggregation.aggregable, TRUE)
	expect_identical(two$flags.is_sdg, FALSE)
	expect_identical(one$flags.is_sdg, TRUE)
	expect_identical(row_of(x, "AA_NEW")$requested_on, "2026-12-04")
	expect_type(x$register$requested_on, "character")
	expect_type(x$register$production.decimals, "integer")
	expect_type(x$register$production.aggregation.aggregable, "logical")
	# A folded text is one line
	expect_identical(one$metadata.definition,
	                 "Share of the example population with the example characteristic, measured in the example survey.")
	# "maybe" is not a boolean: a finding, and the value is not read
	expect_true(is.na(two$production.aggregation.aggregable))
	f <- kind_of(x, "allowed_values")
	expect_identical(f$indicator, "AA_TWO")
	expect_identical(f$field, "production.aggregation.aggregable")
	expect_match(f$message, "is \"maybe\", which does not read as true or false", fixed = TRUE)
	expect_identical(f$line, line_no(d, "register/aa.yml", "        aggregable: maybe"))

	# What R's yaml package alone gives for the same files
	raw <- yaml::read_yaml(file.path(d, "register", "aa", "AA_TWO.yml"))
	expect_identical(raw$rbm$sp_indicator, 1.1)
	raw <- yaml::read_yaml(file.path(d, "register", "aa", "AA_ONE.yml"))
	expect_identical(raw$rbm$sp_indicator, 2.2)
	expect_identical(yaml::yaml.load("a: 012")$a, 10L)
	expect_identical(yaml::yaml.load("a: Yes")$a, TRUE)
	expect_identical(yaml::yaml.load("n: 1"), list(`FALSE` = 1L))
	# The register's reader keeps the text, and the keys
	expect_identical(.dw_reg_yaml_value("n: 012"), list(n = "012"))
})

test_that("values that do not read as their type, or are not allowed, are findings", {
	d <- local_register()
	edit_file(d, "register/aa.yml", "    requested_on: 2026-12-04", "    requested_on: 2026-02-30")
	edit_file(d, "register/aa.yml", "      decimals: 012", "      decimals: 1.5")
	edit_file(d, "register/aa.yml", "    replaced_by: AA_NEW", "    replaced_by: [AA_NEW, AA_ONE]")
	edit_file(d, "register/bb.yml", "    status: pending", "    status: Pending")
	edit_file(d, "register/aa/AA_TWO.yml", "  indicator_type: Outcome", "  indicator_type: outcome")
	x <- reg_read(d)
	f <- kind_of(x, "allowed_values")
	msg <- function(code, field) f$message[f$indicator %in% code & f$field %in% field]
	expect_match(msg("AA_NEW", "requested_on"), "is \"2026-02-30\", which is not a date written YYYY-MM-DD", fixed = TRUE)
	expect_match(msg("AA_ONE", "production.decimals"), "is \"1.5\", which is not a whole number", fixed = TRUE)
	expect_match(msg("AA_OLD", "replaced_by"), "is a list, not one value", fixed = TRUE)
	expect_match(msg("BB_TWO", "status"), "is \"Pending\", which is not one of the allowed values: active, pending, retired", fixed = TRUE)
	expect_match(msg("AA_TWO", "rbm.indicator_type"), "is \"outcome\", which is not one of the allowed values", fixed = TRUE)
	expect_identical(f$file[f$indicator %in% "AA_TWO" & f$field %in% "rbm.indicator_type"], "register/aa/AA_TWO.yml")
	# A value that fails its type is not read; one outside the allowed values is kept
	expect_true(is.na(row_of(x, "AA_NEW")$requested_on))
	expect_true(is.na(row_of(x, "AA_ONE")$production.decimals))
	expect_identical(row_of(x, "BB_TWO")$status, "Pending")
	# A blank text is not set
	edit_file(d, "register/bb.yml", "    name: \"Example indicator B two\"", "    name: \"   \"")
	x <- reg_read(d)
	expect_true(is.na(row_of(x, "BB_TWO")$name))
	expect_true(any(kind_of(x, "required_fields")$indicator %in% "BB_TWO"))
})

test_that("values_from reads the allowed values from a reference column", {
	d <- local_register()
	sub_schema(d, "{file: master, csv: SOURCE_INDICATOR}", "{file: master, values_from: codelist.INDICATOR, csv: SOURCE_INDICATOR}")
	edit_file(d, "register/aa.yml", "        indicator: 012", "        indicator: DM_POP_TOT")
	x <- reg_read(d)
	expect_false(any(kind_of(x, "allowed_values")$field %in% "production.source.indicator"))
	edit_file(d, "register/aa.yml", "        indicator: DM_POP_TOT", "        indicator: NOT_A_CODE")
	x <- reg_read(d)
	f <- kind_of(x, "allowed_values")
	expect_match(f$message[f$field %in% "production.source.indicator"],
	             "is \"NOT_A_CODE\", which is not one of the allowed values: AA_OLD, AA_ONE, AA_TWO, BB_ONE, BB_TWO, DM_POP_TOT.", fixed = TRUE)
	# A column the reference does not have: the schema is broken
	sub_schema(d, "values_from: codelist.INDICATOR,", "values_from: codelist.CODE,")
	expect_error(dw_indicator_register(d, verbose = FALSE),
	             "`values_from: codelist.CODE` names the column `CODE`, which reference/cl_unicef_indicator.csv does not have", fixed = TRUE)
})

test_that("a label is one text or a map by sex, written to three columns", {
	d <- local_register()
	x <- reg_read(d, write = TRUE)
	expect_identical(row_of(x, "AA_ONE")$production.label[[1]],
	                 c(`_T` = "Indicator one", F = "Indicator one, female", M = "Indicator one, male"))
	expect_identical(row_of(x, "AA_TWO")$production.label[[1]], "Indicator two")
	expect_true(is.na(row_of(x, "AA_NEW")$production.label[[1]]))
	csv <- data.table::fread(file.path(d, "generated", "indicator_register.csv"), colClasses = "character",
	                         na.strings = NULL, data.table = FALSE)
	one <- csv[csv$INDICATOR == "AA_ONE", ]
	expect_identical(c(one$LABEL, one$LABEL_F, one$LABEL_M),
	                 c("Indicator one", "Indicator one, female", "Indicator one, male"))
	two <- csv[csv$INDICATOR == "AA_TWO", ]
	expect_identical(c(two$LABEL, two$LABEL_F, two$LABEL_M), c("Indicator two", "", ""))

	edit_file(d, "register/aa.yml", "      label: \"Indicator two\"", "      label: {T: Indicator two}")
	x <- reg_read(d)
	f <- kind_of(x, "allowed_values")
	expect_match(f$message[f$field %in% "production.label"], "has the key(s) T; a label by sex takes _T, F and M", fixed = TRUE)
	expect_true(is.na(row_of(x, "AA_TWO")$production.label[[1]]))
})

test_that("each kind warns by default; enforcement: error makes that kind stop, and the others still warn", {
	made <- c("register_files", "required_fields", "allowed_values", "codelist", "downstream", "generated")
	n <- c(register_files = 1L, required_fields = 3L, allowed_values = 1L, codelist = 4L, downstream = 4L, generated = 4L)
	for (k in made) {
		d <- local_register()
		set_enforcement(d, k, "error")
		r <- run_register(d)
		e <- r$value
		expect_s3_class(e, "dw_register_error")
		expect_identical(unique(e$findings$kind), k, label = k)
		expect_identical(nrow(e$findings), n[[k]], label = k)
		expect_true(all(e$findings$severity == "error"))
		expect_match(conditionMessage(e), sprintf("^\\[cso_toolkit\\.dw_indicator_register\\] The register has findings of kinds that stop: %s \\(%d\\)\\.", k, n[[k]]))
		expect_match(conditionMessage(e), "This kind stops: `enforcement:` in register/_schema.yml sets it to error", fixed = TRUE)
		# The other five kinds warned before it stopped
		expect_length(r$warnings, 5L)
		expect_false(any(grepl(sprintf(" %s finding", k), r$warnings, fixed = TRUE)))
	}
})

test_that("strict = TRUE makes every finding an error for one call, and a call that stops writes nothing", {
	d <- local_register()
	r <- run_register(d, strict = TRUE, write = TRUE)
	e <- r$value
	expect_s3_class(e, "dw_register_error")
	# With write = TRUE, the committed tables are not checked: they are about to be written
	expect_identical(nrow(e$findings), 13L)
	expect_true(all(e$findings$severity == "error"))
	expect_length(r$warnings, 0L)
	expect_false(dir.exists(file.path(d, "generated")))
	# The schema still says warn: the next call warns
	expect_identical(nrow(run_register(d)$value$findings), 17L)

	d <- local_register()
	set_enforcement(d, "codelist", "error")
	expect_error(suppressWarnings(dw_indicator_register(d, write = TRUE, verbose = FALSE)), class = "dw_register_error")
	expect_false(dir.exists(file.path(d, "generated")))
})

test_that("a broken schema stops the call, listing every problem", {
	cases <- list(
		list(function(d) unlink(file.path(d, "register", "_schema.yml")), "the file does not exist"),
		list(function(d) put_file(d, "register/_schema.yml", c("fields:", "  name: {file: master")), "it does not parse (line "),
		list(function(d) edit_file(d, "register/_schema.yml", "enforcement:", "enforcment:"),
		     "`enforcment` is not a key of the schema"),
		list(function(d) set_enforcement(d, "codelist", "stop"), "enforcement: `codelist` is \"stop\"; use warn or error"),
		list(function(d) edit_file(d, "register/_schema.yml", "enforcement:", c("enforcement:", "  typo_kind: warn")),
		     "enforcement: `typo_kind` is not a kind of finding"),
		list(function(d) unlink(file.path(d, "reference", "rdm_indicators.yml")),
		     "references: `rdm`: the file reference/rdm_indicators.yml does not exist"),
		list(function(d) put_file(d, "reference/cl_unicef_indicator.csv", c("CODE,INDICATOR_NAME", "AA_ONE,x")),
		     "it has no column `INDICATOR`, the key the schema gives it"),
		list(function(d) sub_schema(d, "compare: rdm.definition", "compare: rmd.definition"),
		     "names the reference `rmd`, which `references:` does not have"),
		list(function(d) sub_schema(d, "compare: codelist.INDICATOR_NAME", "compare: codelist.NAME"),
		     "names the column `NAME`, which reference/cl_unicef_indicator.csv does not have"),
		list(function(d) sub_schema(d, "{file: deep_dive}", "{file: deep_dive, requird: true}"),
		     "fields: `metadata.numerator`: `requird` is not a key a field can have"),
		list(function(d) sub_schema(d, "type: integer", "type: number"), "fields: `production.decimals`: `type` must be one of"),
		list(function(d) sub_schema(d, "{file: master, csv: REPLACES}", "{file: masters, csv: REPLACES}"),
		     "fields: `replaces`: `file` must be master or deep_dive"),
		list(function(d) sub_schema(d, "csv: SDG_TARGET", "csv: SP_INDICATOR"), "the column SP_INDICATOR is given twice"),
		list(function(d) sub_schema(d, "csv: SOURCE}", "csv: LABEL_F}"), "the column LABEL_F is given twice"),
		list(function(d) sub_schema(d, "{file: deep_dive}", "{file: deep_dive, scope: sector}"),
		     "a field set once for the sector (scope: sector) lives in the master"),
		list(function(d) sub_schema(d, "compare: rdm.is_sdg,", "compare: rdm.is_sdg, values: [a, b],"),
		     "`values` is for text fields; this field's type is logical"),
		list(function(d) add_field(d, "  production: {file: master}"), "`production` is a field and also holds fields"),
		list(function(d) add_field(d, "  rbm.owner: {file: master}"), "`rbm` starts fields of both the master and the deep dive"),
		list(function(d) add_field(d, "  defaults.x: {file: master}"), "`defaults` is a key the sector master keeps for itself"),
		list(function(d) drop_field(d, "name"),
		     "fields: `name` must be a field of the master, set for each indicator")
	)
	for (cs in cases) {
		d <- local_register()
		cs[[1]](d)
		e <- tryCatch(suppressWarnings(dw_indicator_register(d, write = TRUE, verbose = FALSE)), error = function(e) e)
		expect_s3_class(e, "error")
		m <- conditionMessage(e)
		expect_match(m, "^\\[cso_toolkit\\.dw_indicator_register\\] The register's schema is broken, so the register was not read: register/_schema.yml\n")
		expect_match(m, cs[[2]], fixed = TRUE)
		expect_match(m, "\n  Why: ", fixed = TRUE)
		expect_match(m, "\n  Fix: ", fixed = TRUE)
		expect_false(inherits(e, "dw_register_error"))
		expect_false(dir.exists(file.path(d, "generated")))
	}
	# Two problems at once: both listed in the one error
	d <- local_register()
	sub_schema(d, "compare: rdm.definition", "compare: rmd.definition")
	sub_schema(d, "type: integer", "type: number")
	m <- tryCatch(dw_indicator_register(d, verbose = FALSE), error = conditionMessage)
	expect_match(m, "\n  - fields: `production.decimals`: `type` must be one of", fixed = TRUE)
	expect_match(m, "\n  - fields: `metadata.definition`: `compare: rmd.definition` names the reference `rmd`", fixed = TRUE)
})

test_that("a reference that is not UTF-8 text stops the call, naming its file and first line that is not (#503)", {
	# Put one byte at the end of line `n` of a file, in its raw bytes
	put_byte <- function(d, rel, n, byte) {
		p <- file.path(d, rel)
		b <- readBin(p, "raw", file.size(p))
		at <- which(b == as.raw(0x0a))[n] - 1L
		writeBin(c(b[seq_len(at)], as.raw(byte), b[(at + 1L):length(b)]), p)
	}
	stops_with <- function(d, text) {
		e <- tryCatch(suppressWarnings(dw_indicator_register(d, write = TRUE, verbose = FALSE)), error = function(e) e)
		expect_s3_class(e, "error")
		m <- conditionMessage(e)
		expect_match(m, "^\\[cso_toolkit\\.dw_indicator_register\\] The register's schema is broken, so the register was not read: register/_schema.yml\n")
		expect_match(m, text, fixed = TRUE)
		expect_false(inherits(e, "dw_register_error"))
		expect_false(dir.exists(file.path(d, "generated")))
	}
	csv <- "reference/cl_unicef_indicator.csv"
	# A CSV saved in Latin-1 (here an o-circumflex, 0xF4), as a spreadsheet may save it: before #503,
	# R's bare "input string ... is invalid UTF-8", with no file named
	d <- local_register()
	put_byte(d, csv, 3L, 0xF4)
	stops_with(d, sprintf("\n  - references: `codelist` (%s): it is not UTF-8 text (line 3); save it as UTF-8\n", csv))
	# A NUL byte is not text either
	d <- local_register()
	put_byte(d, csv, 2L, 0x00)
	stops_with(d, "(reference/cl_unicef_indicator.csv): it is not UTF-8 text (line 2); save it as UTF-8")
	# A YAML reference that is not UTF-8 keeps the message it had
	d <- local_register()
	put_byte(d, "reference/rdm_indicators.yml", 3L, 0xF4)
	stops_with(d, "\n  - references: `rdm` (reference/rdm_indicators.yml): it does not parse: it is not UTF-8 text\n")
	# A UTF-8 byte-order mark is UTF-8: the CSV reads as it did without one
	d <- local_register()
	p <- file.path(d, csv)
	writeBin(c(as.raw(c(0xef, 0xbb, 0xbf)), readBin(p, "raw", file.size(p))), p)
	expect_identical(reg_read(d)$findings, reg_read(local_register())$findings)
})

test_that("a master that does not parse is skipped, with its file and line; its codes are not registered", {
	d <- local_register()
	edit_file(d, "register/bb.yml", "    status: pending", "   status: pending")
	x <- reg_read(d)
	f <- kind_of(x, "register_files")
	b <- f[f$file %in% "register/bb.yml", , drop = FALSE]
	expect_identical(nrow(b), 1L)
	expect_match(b$message, "register/bb.yml does not parse: ", fixed = TRUE)
	expect_match(b$message, "The file is skipped, so its indicators are not registered.", fixed = TRUE)
	expect_identical(b$line, line_no(d, "register/bb.yml", "   status: pending"))
	expect_false(any(startsWith(x$register$indicator, "BB_")))
	# Its deep dives are covered by the master's own finding
	expect_false(any(startsWith(f$file, "register/bb/")))
	# The other master is read as before
	expect_identical(x$register$indicator, c("AA_NEW", "AA_OLD", "AA_ONE", "AA_TWO"))

	# A key given twice: the line of the second
	d <- local_register()
	edit_file(d, "register/bb.yml", "  BB_ACT:", c("  BB_ONE:", "    name: \"Again\"", "  BB_ACT:"))
	x <- reg_read(d)
	b <- kind_of(x, "register_files")
	b <- b[b$file %in% "register/bb.yml", , drop = FALSE]
	expect_match(b$message, "Duplicate map key: 'BB_ONE'", fixed = TRUE)
	expect_identical(b$line, max(line_no(d, "register/bb.yml", "  BB_ONE:")))

	# A deep dive that does not parse: skipped; its indicator stays registered
	d <- local_register()
	put_file(d, "register/aa/AA_TWO.yml", c("rbm:", "\tsp_indicator: 1.10"))
	x <- reg_read(d)
	b <- kind_of(x, "register_files")
	b <- b[b$file %in% "register/aa/AA_TWO.yml", , drop = FALSE]
	expect_identical(b$indicator, "AA_TWO")
	expect_identical(b$line, 2L)
	expect_match(b$message, "the indicator has no deep-dive values", fixed = TRUE)
	expect_true(is.na(row_of(x, "AA_TWO")$rbm.sp_indicator))
	expect_true(is.na(row_of(x, "AA_TWO")$deep_dive))
	expect_identical(row_of(x, "AA_TWO")$name, "Example indicator two")
})

test_that("a code in two masters is registered in neither, and a deep dive needs its master's entry", {
	d <- local_register()
	edit_file(d, "register/aa.yml", "  AA_OLD:",
	          c("  BB_ONE:", "    name: \"Example indicator B one\"", "    status: active", "", "  AA_OLD:"))
	x <- reg_read(d)
	f <- kind_of(x, "register_files")
	two <- f[f$indicator %in% "BB_ONE", , drop = FALSE]
	expect_identical(two$file, c("register/aa.yml", "register/bb.yml"))
	expect_match(two$message, "BB_ONE is in more than one sector master (register/aa.yml, register/bb.yml); it is not registered", fixed = TRUE)
	expect_identical(two$line[1], line_no(d, "register/aa.yml", "  BB_ONE:"))
	expect_false("BB_ONE" %in% x$register$indicator)
	# Its deep dive is not reported as one without a master entry
	expect_false(any(f$file %in% "register/bb/BB_ONE.yml"))
	y <- .dw_register_load(d, check_generated = FALSE)
	expect_identical(y$unregistered$indicator, c("BB_ONE", "BB_ONE"))
	expect_identical(y$unregistered$sector, c("aa", "bb"))

	# The fixture's BB_GHOST: a deep dive whose code is not in its master
	d <- local_register()
	put_file(d, "register/cc/CC_ONE.yml", "metadata: {definition: x}")
	put_file(d, "register/bb/AA_ONE.yml", "metadata: {definition: x}")
	put_file(d, "register/dd.yaml", "indicators: {DD_ONE: {name: x, status: active}}")
	x <- reg_read(d)
	f <- kind_of(x, "register_files")
	expect_match(f$message[f$file %in% "register/bb/BB_GHOST.yml"],
	             "BB_GHOST: the deep dive's code is not in the sector master register/bb.yml; the file is not read.", fixed = TRUE)
	# In the wrong sector's folder
	expect_match(f$message[f$file %in% "register/bb/AA_ONE.yml"], "AA_ONE: the deep dive's code is not in the sector master register/bb.yml", fixed = TRUE)
	expect_match(f$message[f$file %in% "register/cc/"], "there is no sector master register/cc.yml", fixed = TRUE)
	expect_match(f$message[f$file %in% "register/dd.yaml"], "is named .yaml; the register reads .yml files only", fixed = TRUE)
	expect_false(any(c("BB_GHOST", "CC_ONE", "DD_ONE") %in% x$register$indicator))
})

test_that("codes are valid Windows file names, and no two differ only by case", {
	d <- local_register()
	edit_file(d, "register/bb.yml", "  BB_ACT:",
	          c("  aa_one:", "    name: x", "    status: active", "  \"BB X\":", "    name: y", "    status: active", "  BB_ACT:"))
	x <- reg_read(d)
	f <- kind_of(x, "register_files")
	expect_match(f$message[f$indicator %in% "BB X"], "BB X is not a valid code: a code uses only A-Z, a-z, 0-9, _ and -, at most 46 characters", fixed = TRUE)
	expect_match(f$message[f$indicator %in% "aa_one"], "aa_one and AA_ONE differ only by case", fixed = TRUE)
	expect_match(f$message[f$indicator %in% "AA_ONE"], "AA_ONE and aa_one differ only by case", fixed = TRUE)
	expect_identical(f$file[f$indicator %in% "AA_ONE"], "register/aa.yml")
})

test_that("the codelist and the pending list are checked against the register", {
	d <- local_register()
	x <- reg_read(d)
	f <- kind_of(x, "codelist")
	expect_identical(f$indicator, c("AA_NEW", "BB_ACT", "BB_TWO", "ZZ_LOST"))
	expect_match(f$message[1], "AA_NEW is pending, but it has no `name`", fixed = TRUE)
	expect_identical(f$field[1], "name")
	expect_match(f$message[2], "BB_ACT is active, but it is not in the codelist (reference/cl_unicef_indicator.csv).", fixed = TRUE)
	expect_match(f$message[3], "BB_TWO is pending, and it is now in the codelist (reference/cl_unicef_indicator.csv): it can become active.", fixed = TRUE)
	expect_match(f$message[4], "ZZ_LOST is in the pending list (reference/indicator_codes_pending.csv), but it is not in the register.", fixed = TRUE)
	expect_identical(f$file[4], "reference/indicator_codes_pending.csv")
	expect_identical(f$line[2], line_no(d, "register/bb.yml", "  BB_ACT:"))
	# AA_OLD is retired and in the codelist; AA_NEW is pending and in the pending list: no finding
	expect_false(any(f$indicator %in% "AA_OLD"))

	# A pending-list code that the register has as active
	x0 <- read_file(d, "reference/indicator_codes_pending.csv")
	put_file(d, "reference/indicator_codes_pending.csv", c(x0, "BB_ONE,Example indicator B one,UNICEF:BB(1.0),2026-01-01,,"))
	x <- reg_read(d)
	f <- kind_of(x, "codelist")
	expect_match(f$message[f$indicator %in% "BB_ONE"],
	             "BB_ONE is in the pending list (reference/indicator_codes_pending.csv), but the register has it as active.", fixed = TRUE)
})

test_that("downstream: differences from the published copies, and texts that are cut short", {
	d <- local_register()
	x <- reg_read(d)
	df <- x$differences
	expect_identical(names(df), c("INDICATOR", "SECTOR", "FIELD", "TARGET", "REGISTER_VALUE", "TARGET_VALUE", "DIFFERENCE"))
	expect_identical(df$INDICATOR, c("BB_ACT", "BB_ONE", "BB_ONE"))
	expect_identical(df$FIELD, c("name", "name", "metadata.definition"))
	expect_identical(df$TARGET, c("codelist", "codelist", "rdm"))
	expect_identical(df$DIFFERENCE, c("register only", "differs", "differs"))
	expect_identical(df$REGISTER_VALUE[2], "Example indicator B one")
	expect_identical(df$TARGET_VALUE[2], "Example indicator B 1")
	expect_identical(df$TARGET_VALUE[1], "")
	f <- kind_of(x, "downstream")
	cut <- f[grepl("cut short", f$message, fixed = TRUE), , drop = FALSE]
	expect_identical(cut$indicator, "AA_ONE")
	expect_identical(cut$field, "metadata.definition")
	expect_match(cut$message, "refresh reference/rdm_indicators.yml with the full texts", fixed = TRUE)
	expect_identical(cut$line, 3L)
	# The register's full text starts with what is left of the cut one: no difference.
	# 1.10 and '1.10', true and true, no and false are the same. AA_NEW is pending and not
	# published yet: not compared.
	expect_false(any(df$INDICATOR %in% c("AA_ONE", "AA_TWO", "AA_NEW")))

	# Differences of white space only are not differences
	put_file(d, "register/bb/BB_ONE.yml", c("metadata:", "  definition: |", "    Old  definition of example", "    indicator B one."))
	# A full text that does not start with the cut one: both a cut finding and a difference
	put_file(d, "register/aa/AA_ONE.yml", c("metadata:", "  definition: Another definition.", "flags:", "  is_sdg: true"))
	# A boolean that differs
	put_file(d, "register/aa/AA_TWO.yml", c("rbm:", "  sp_indicator: 1.10", "flags:", "  is_sdg: yes"))
	x <- reg_read(d)
	df <- x$differences
	expect_false(any(df$INDICATOR == "BB_ONE" & df$FIELD == "metadata.definition"))
	one <- df[df$INDICATOR == "AA_ONE", , drop = FALSE]
	expect_identical(one$FIELD, c("metadata.definition", "rbm.sp_indicator"))
	expect_identical(one$DIFFERENCE, c("differs", "target only"))
	expect_true(any(grepl("cut short", kind_of(x, "downstream")$message, fixed = TRUE)))
	two <- df[df$INDICATOR == "AA_TWO", , drop = FALSE]
	expect_identical(two$FIELD, "flags.is_sdg")
	expect_identical(c(two$REGISTER_VALUE, two$TARGET_VALUE), c("true", "false"))
})

test_that("write = TRUE writes the four tables: UTF-8, LF only, sorted by code, the same bytes every time", {
	d1 <- local_register()
	d2 <- local_register()
	for (d in c(d1, d2)) {
		edit_file(d, "register/bb.yml", "    name: \"Example indicator B active\"", "    name: \"Example indicator B act\u00edve\"")
	}
	x1 <- reg_read(d1, write = TRUE)
	expect_identical(x1$written, paste0("generated/", TABLES))
	# Another folder, another collation order: the same bytes
	x2 <- withr::with_collate("C", reg_read(d2, write = TRUE))
	for (f in TABLES) {
		p1 <- file.path(d1, "generated", f)
		b1 <- readBin(p1, "raw", file.size(p1))
		p2 <- file.path(d2, "generated", f)
		expect_identical(b1, readBin(p2, "raw", file.size(p2)), label = f)
		expect_false(any(b1 == as.raw(13L)), label = f)
		expect_identical(b1[length(b1)], as.raw(10L), label = f)
		expect_false(identical(b1[1:3], as.raw(c(0xef, 0xbb, 0xbf))), label = f)
		txt <- rawToChar(b1)
		Encoding(txt) <- "UTF-8"
		expect_true(validUTF8(txt), label = f)
	}
	csv <- data.table::fread(file.path(d1, "generated", "indicator_register.csv"), colClasses = "character",
	                         na.strings = NULL, encoding = "UTF-8", data.table = FALSE)
	expect_identical(csv$INDICATOR, sort(csv$INDICATOR, method = "radix"))
	expect_identical(csv$INDICATOR, x1$register$indicator)
	expect_identical(names(csv)[1:2], c("INDICATOR", "SECTOR"))
	expect_identical(utils::tail(names(csv), 2L), c("SOURCE_FILE", "DEEP_DIVE"))
	expect_identical(csv$NAME[csv$INDICATOR == "BB_ACT"], "Example indicator B act\u00edve")
	expect_identical(csv$SP_INDICATOR[csv$INDICATOR == "AA_TWO"], "1.10")
	expect_identical(csv$DECIMALS[csv$INDICATOR == "AA_ONE"], "12")
	expect_identical(csv$AGGREGABLE[csv$INDICATOR == "AA_ONE"], "TRUE")
	expect_identical(csv$NAME[csv$INDICATOR == "AA_OLD"], "Example indicator, old")
	# Fields with no csv: column are not in the table
	expect_false(any(c("NOTE", "DEFINITION") %in% names(csv)))

	comp <- data.table::fread(file.path(d1, "generated", "metadata_completeness.csv"), colClasses = "character",
	                          na.strings = NULL, data.table = FALSE)
	expect_identical(names(comp), c("SECTOR", "SECTION", "FIELD", "FILE", "NEED", "INDICATORS", "FILLED", "SHARE"))
	row <- function(s, fld) unlist(comp[comp$SECTOR == s & comp$FIELD == fld, c("NEED", "INDICATORS", "FILLED", "SHARE")])
	expect_identical(unname(row("aa", "name")), c("required", "4", "3", "0.750"))
	expect_identical(unname(row("bb", "requested_on")), c("optional", "3", "1", "0.333"))
	expect_identical(unname(row("aa", "domain")), c("required_if sector_has_domains", "4", "3", "0.750"))
	expect_identical(unname(row("aa", "rbm.sp_indicator")), c("optional", "4", "2", "0.500"))
	expect_identical(unique(comp$SECTION[startsWith(comp$FIELD, "flags.")]), "flags")
	expect_identical(nrow(comp), 2L * 25L)

	# Written again: nothing changes, so nothing is written
	expect_identical(reg_read(d1, write = TRUE)$written, character(0))
	# The committed tables are up to date
	expect_identical(nrow(kind_of(reg_read(d1), "generated")), 0L)
})

test_that("write = FALSE writes nothing, and reports the committed tables that are out of date", {
	d <- local_register()
	files <- function() sort(list.files(d, recursive = TRUE, all.files = TRUE, include.dirs = TRUE))
	before <- files()
	sums <- tools::md5sum(file.path(d, before[!dir.exists(file.path(d, before))]))
	x <- reg_read(d)
	expect_identical(files(), before)
	expect_identical(tools::md5sum(names(sums)), sums)
	expect_false(dir.exists(file.path(d, "generated")))
	g <- kind_of(x, "generated")
	expect_identical(g$file, paste0("generated/", sort(TABLES, method = "radix")))
	expect_match(g$message, "is missing: dw_indicator_register(write = TRUE) writes it.", fixed = TRUE)

	reg_read(d, write = TRUE)
	edit_file(d, "register/bb.yml", "    name: \"Example indicator B two\"", "    name: \"Example indicator B 2\"")
	x <- reg_read(d)
	g <- kind_of(x, "generated")
	expect_identical(g$file, c("generated/downstream_differences.csv", "generated/indicator_register.csv"))
	expect_match(g$message, "is out of date: it does not match the register and reference/.", fixed = TRUE)
})

test_that("register.schema.json is valid JSON and covers every field and every key of the register's files", {
	d <- local_register()
	reg_read(d, write = TRUE)
	p <- file.path(d, "generated", "register.schema.json")
	txt <- rawToChar(readBin(p, "raw", file.size(p)))
	expect_true(jsonlite::validate(txt))
	js <- jsonlite::fromJSON(txt, simplifyVector = FALSE)
	expect_identical(js[["$schema"]], "http://json-schema.org/draft-07/schema#")
	expect_false(js$additionalProperties)

	resolve <- function(n) {
		if (!is.null(n[["$ref"]])) return(resolve(js$definitions[[sub("#/definitions/", "", n[["$ref"]], fixed = TRUE)]]))
		if (!is.null(n$allOf) && is.null(n$properties)) return(resolve(n$allOf[[1]]))
		if (!is.null(n$anyOf)) {
			obj <- Filter(function(b) !is.null(resolve(b)$properties), n$anyOf)
			if (length(obj)) return(resolve(obj[[1]]))
		}
		n
	}
	# Every field of the schema is a property at its path, typed as the schema says
	fields <- yaml::read_yaml(file.path(d, "register", "_schema.yml"))$fields
	expect_identical(length(fields), 25L)
	for (path in names(fields)) {
		spec <- fields[[path]]
		n <- if (spec$file == "master" && !identical(spec$scope, "sector")) js$definitions$indicator else js
		for (s in strsplit(path, ".", fixed = TRUE)[[1]]) n <- resolve(n)$properties[[s]]
		expect_false(is.null(n), label = path)
		type <- spec$type %||% "string"
		if (type == "logical") expect_identical(unlist(n$type), c("boolean", "null"), label = path)
		if (type == "integer") expect_identical(unlist(n$type), c("integer", "null"), label = path)
		if (type == "date") expect_identical(n$pattern, "^[0-9]{4}-[0-9]{2}-[0-9]{2}$", label = path)
		if (type == "string_or_by_sex") expect_false(is.null(n$anyOf), label = path)
		if (!is.null(spec$values)) expect_true(all(spec$values %in% unlist(n$enum)), label = path)
	}
	# Every key of every file of the fixture register is accepted
	accepts <- function(n, v, where) {
		if (!is.list(v) || is.null(names(v))) return(character(0))
		n <- resolve(n)
		bad <- character(0)
		for (k in names(v)) {
			sub <- n$properties[[k]]
			if (is.null(sub) && is.list(n$additionalProperties)) sub <- n$additionalProperties
			if (is.null(sub)) bad <- c(bad, paste0(where, k)) else bad <- c(bad, accepts(sub, v[[k]], paste0(where, k, ".")))
		}
		bad
	}
	files <- list.files(file.path(d, "register"), pattern = "\\.yml$", recursive = TRUE)
	files <- files[files != "_schema.yml"]
	expect_length(files, 6L)
	for (f in files) {
		v <- yaml::read_yaml(file.path(d, "register", f))
		expect_identical(accepts(js, v, ""), character(0), label = f)
	}
	# ... and a key the schema does not have is not
	expect_identical(accepts(js, list(indicators = list(AA_ONE = list(production = list(colour = "blue")))), ""),
	                 "indicators.AA_ONE.production.colour")
	expect_identical(js$definitions$code$pattern, "^[A-Za-z0-9_-]{1,46}$")
	# A master cannot have the deep dive's sections
	expect_identical(js$allOf[[1]][["then"]]$properties, list(metadata = FALSE, rbm = FALSE, flags = FALSE))
})

test_that("the toolkit's template register reads with no finding, and its generated tables are up to date", {
	repo <- normalizePath(testthat::test_path("..", "..", ".."), winslash = "/", mustWork = FALSE)
	tpl <- file.path(repo, "templates", "metadata")
	skip_if_not(dir.exists(tpl), "templates/ is not here (R CMD check)")
	d <- withr::local_tempdir()
	file.copy(list.files(tpl, full.names = TRUE), d, recursive = TRUE)
	# strict = TRUE: any finding, of any kind, stops the call
	x <- dw_indicator_register(d, strict = TRUE, verbose = FALSE)
	expect_identical(nrow(x$findings), 0L)
	expect_identical(x$register$indicator, c("XX_EXAMPLE", "XX_REQUESTED"))
	expect_identical(row_of(x, "XX_EXAMPLE")$rbm.sp_indicator, "2.2")
	sch <- .dw_reg_schema(d, "test")
	# Every field of the plan's schema (#462, section 3.2) ...
	plan_fields <- c("owners.database_manager", "owners.unit_chief", "name", "status", "domain", "requested_on",
	                 "replaces", "note", "replaced_by", "production.dataflow", "production.output", "production.label",
	                 "production.unit.measure", "production.unit.multiplier", "production.source.name",
	                 "production.source.indicator", "production.aggregation.aggregable", "production.aggregation.method",
	                 "production.aggregation.weight", "production.aggregation.universe", "metadata.definition",
	                 "metadata.numerator", "metadata.denominator", "metadata.computation_method", "metadata.custodian",
	                 "metadata.sector", "metadata.domain", "metadata.subdomain", "rbm.sdg_target", "rbm.sp_indicator",
	                 "rbm.indicator_type", "flags.is_sdg", "flags.is_sowc", "flags.is_countdown2030",
	                 "flags.is_unicef_custodian", "flags.is_emergency", "flags.is_covid")
	expect_setequal(sch$paths, plan_fields)
	# ... with the RBM fields optional (D11)
	rbm <- sch$fields[startsWith(names(sch$fields), "rbm.")]
	expect_false(any(vapply(rbm, function(f) f$required || !is.na(f$required_if), logical(1))))
	expect_true(sch$fields[["owners.unit_chief"]]$scope == "sector")
	expect_identical(sch$fields[["production.label"]]$type, "string_or_by_sex")
})

test_that("dir defaults to the folder of the profile's dw_run_plan, else dwMetaData, else projectFolder", {
	d <- local_register()
	g <- c("projectFolder", "dw_run_plan", "dwMetaData")
	genv <- globalenv()
	old <- lapply(g, function(k) if (exists(k, envir = genv, inherits = FALSE)) list(get(k, envir = genv)))
	names(old) <- g
	withr::defer(for (k in g) {
		if (exists(k, envir = genv, inherits = FALSE)) rm(list = k, envir = genv)
		if (!is.null(old[[k]])) assign(k, old[[k]][[1]], envir = genv)
	})
	for (k in g) if (exists(k, envir = genv, inherits = FALSE)) rm(list = k, envir = genv)
	expect_error(dw_indicator_register(verbose = FALSE), "No metadata folder: `dir` was not given", fixed = TRUE)
	# A relative dw_run_plan is taken from projectFolder
	assign("projectFolder", dirname(d), envir = genv)
	assign("dw_run_plan", file.path(basename(d), "run_plan.yml"), envir = genv)
	expect_identical(normalizePath(reg_read(NULL)$dir), normalizePath(d))
	assign("dw_run_plan", file.path(d, "run_plan.yml"), envir = genv)
	expect_identical(normalizePath(reg_read(NULL)$dir), normalizePath(d))
	# No dw_run_plan: the profile's metadata folder, then projectFolder
	rm(list = "dw_run_plan", envir = genv)
	assign("dwMetaData", d, envir = genv)
	expect_identical(normalizePath(reg_read(NULL)$dir), normalizePath(d))
	rm(list = "dwMetaData", envir = genv)
	expect_error(dw_indicator_register(verbose = FALSE), "There is no register/ folder in ", fixed = TRUE)
	assign("projectFolder", d, envir = genv)
	expect_identical(normalizePath(reg_read(NULL)$dir), normalizePath(d))
	expect_identical(.dw_register_dir("elsewhere"), "elsewhere")
})

test_that("arguments are checked, and a folder with no register/ is an error", {
	d <- local_register()
	expect_error(dw_indicator_register(d, write = NA), "[cso_toolkit.dw_indicator_register] `write` must be TRUE or FALSE", fixed = TRUE)
	expect_error(dw_indicator_register(d, strict = "yes"), "`strict` must be TRUE or FALSE", fixed = TRUE)
	expect_error(dw_indicator_register(c(d, d)), "`dir` must be one folder path", fixed = TRUE)
	expect_error(dw_indicator_register(withr::local_tempdir()), "There is no register/ folder in ", fixed = TRUE)
})

test_that("verbose shows a summary, debug the detail; both off by verbose = FALSE", {
	d <- local_register()
	m <- testthat::capture_messages(suppressWarnings(dw_indicator_register(d, verbose = TRUE)))
	expect_match(m[1], "2 sector master(s), 7 indicator(s), 3 with a deep dive.", fixed = TRUE)
	expect_match(m[1], "findings: register_files 1, required_fields 3, allowed_values 1, codelist 4, downstream 4, generated 4", fixed = TRUE)
	m <- testthat::capture_messages(suppressWarnings(dw_indicator_register(d, write = TRUE, verbose = TRUE)))
	expect_match(m[2], "wrote generated/indicator_register.csv, ", fixed = TRUE)
	m <- testthat::capture_messages(suppressWarnings(dw_indicator_register(d, write = TRUE, verbose = TRUE)))
	expect_match(m[2], "generated/ is up to date: nothing to write", fixed = TRUE)
	m <- testthat::capture_messages(suppressWarnings(dw_indicator_register(d, debug = TRUE)))
	expect_true(any(grepl("[cso_toolkit.dw_indicator_register:debug] schema: 25 fields; references: codelist (6 rows), pending (3 rows), rdm (3 rows)", m, fixed = TRUE)))
	expect_length(testthat::capture_messages(suppressWarnings(dw_indicator_register(d, verbose = FALSE))), 0L)
})

test_that("the seam for dw_run(): load raises and writes nothing; codes by sector and domain; raise under the caller's name", {
	d <- local_register()
	expect_no_warning(y <- .dw_register_load(d))
	expect_false(dir.exists(file.path(d, "generated")))
	expect_identical(y$counts[["generated"]], 4L)
	expect_identical(.dw_register_counts(y$findings), y$counts)
	expect_identical(y$masters$read, c(TRUE, TRUE))
	expect_identical(names(y$tables), TABLES)

	codes <- .dw_register_codes(y)
	expect_identical(names(codes), c("sector", "domain", "indicator", "status"))
	expect_identical(codes$indicator, c("AA_ONE", "AA_TWO", "AA_NEW", "AA_OLD", "BB_ACT", "BB_ONE", "BB_TWO"))
	expect_identical(codes$domain, c("Domain A", "Domain A", "Domain B", NA, NA, NA, NA))
	expect_identical(.dw_register_codes(y, sector = "aa", domain = "Domain A")$indicator, c("AA_ONE", "AA_TWO"))
	expect_identical(.dw_register_codes(y, sector = "bb")$status, c("active", "active", "pending"))
	expect_identical(nrow(.dw_register_codes(y, sector = "zz")), 0L)
	# The export's result works too
	expect_identical(.dw_register_codes(reg_read(d))$indicator, codes$indicator)

	f <- y$findings
	f$severity[f$kind == "codelist"] <- "error"
	w <- character(0)
	e <- withCallingHandlers(tryCatch(.dw_register_raise(f, fn = "dw_run"), dw_register_error = function(e) e),
	                         warning = function(cond) { w <<- c(w, conditionMessage(cond)); invokeRestart("muffleWarning") })
	expect_s3_class(e, "dw_register_error")
	expect_identical(unique(e$findings$kind), "codelist")
	expect_match(conditionMessage(e), "^\\[cso_toolkit\\.dw_run\\] ")
	expect_length(w, 5L)
	expect_true(all(startsWith(w, "[cso_toolkit.dw_run] ")))
	expect_identical(.dw_register_raise(f[0, ]), f[0, ])
})

# The fixture register laid out as the schema's `layout:` says: by default a
# folder per sector, <sector>/register.yml and <sector>/indicators/<CODE>.yml
mirror_register <- function(d, master = "{sector}/register.yml", deep_dive = "{sector}/indicators/{code}.yml") {
	move <- function(from, to) {
		dir.create(dirname(to), recursive = TRUE, showWarnings = FALSE)
		stopifnot(file.rename(from, to))
	}
	for (s in c("aa", "bb")) {
		move(file.path(d, "register", paste0(s, ".yml")), file.path(d, gsub("{sector}", s, master, fixed = TRUE)))
		for (f in list.files(file.path(d, "register", s))) {
			to <- gsub("{code}", sub("\\.yml$", "", f), gsub("{sector}", s, deep_dive, fixed = TRUE), fixed = TRUE)
			move(file.path(d, "register", s, f), file.path(d, to))
		}
		if (!length(list.files(file.path(d, "register", s)))) unlink(file.path(d, "register", s), recursive = TRUE)
	}
	add_field(d, c("layout:", sprintf("  master: \"%s\"", master), sprintf("  deep_dive: \"%s\"", deep_dive)))
	d
}

test_that("the schema's layout puts the masters and the deep dives where the repository wants them", {
	x0 <- reg_read(local_register())
	d <- mirror_register(local_register())
	x <- reg_read(d)
	# The same register, read from the new places
	same <- setdiff(names(x$register), c("source_file", "deep_dive"))
	expect_identical(x$register[same], x0$register[same])
	expect_identical(x$register$source_file, rep(c("aa/register.yml", "bb/register.yml"), c(4L, 3L)))
	expect_identical(x$register$deep_dive,
	                 c(NA, NA, "aa/indicators/AA_ONE.yml", "aa/indicators/AA_TWO.yml", NA, "bb/indicators/BB_ONE.yml", NA))
	expect_identical(x$counts, x0$counts)
	expect_identical(.dw_register_load(d, check_generated = FALSE)$masters$file, c("aa/register.yml", "bb/register.yml"))
	t0 <- .dw_register_load(local_register(), check_generated = FALSE)$tables
	t1 <- .dw_register_load(d, check_generated = FALSE)$tables
	expect_identical(t1[c("metadata_completeness.csv", "downstream_differences.csv")],
	                 t0[c("metadata_completeness.csv", "downstream_differences.csv")])
	expect_match(t1[["register.schema.json"]],
	             "A sector master (<sector>/register.yml) or a deep dive (<sector>/indicators/<CODE>.yml).", fixed = TRUE)
	# Findings name the files where they are
	f <- kind_of(x, "register_files")
	expect_identical(f$file, "bb/indicators/BB_GHOST.yml")
	expect_match(f$message, "the deep dive's code is not in the sector master bb/register.yml", fixed = TRUE)
	expect_true(all(kind_of(x, "required_fields")$file %in% c("aa/register.yml", "bb/register.yml")))
	expect_identical(kind_of(x, "downstream")$file[kind_of(x, "downstream")$indicator == "AA_ONE"][1], "aa/indicators/AA_ONE.yml")
	# A field in the wrong file is told where it belongs, by the layout's paths
	edit_file(d, "aa/register.yml", "  AA_TWO:", c("  AA_TWO:", "    metadata: {definition: here}"))
	edit_file(d, "aa/indicators/AA_ONE.yml", "metadata:", c("status: active", "metadata:"))
	f <- kind_of(reg_read(d), "register_files")
	expect_match(f$message[f$indicator %in% "AA_TWO" & f$field == "metadata.definition"],
	             "belongs in the deep dive, aa/indicators/AA_TWO.yml, not in the master", fixed = TRUE)
	expect_match(f$message[f$indicator %in% "AA_ONE" & f$field == "status"],
	             "belongs in the sector master, in the indicator's entry in aa/register.yml, not in its deep dive", fixed = TRUE)
	# A sector whose name starts with _ is not one: its master is not read, and
	# its deep dives are reported as having no master, as under register/
	put_file(d, "_archive/register.yml", "indicators: {ZZ_OLD: {name: x, status: active}}")
	put_file(d, "_archive/indicators/ZZ_OLD.yml", "metadata: {definition: x}")
	put_file(d, "_archive/indicators/ZZ_OLD2.yaml", "metadata: {definition: x}")
	put_file(d, "_archive/register.yaml", "indicators: {}")
	y <- reg_read(d)
	expect_false("ZZ_OLD" %in% y$register$indicator)
	expect_false("_archive" %in% .dw_register_load(d, check_generated = FALSE)$masters$sector)
	f <- y$findings[grepl("^_archive", y$findings$file), ]
	expect_setequal(f$file, c("_archive/indicators/", "_archive/indicators/ZZ_OLD2.yaml", "_archive/register.yaml"))
	expect_match(f$message[f$file == "_archive/indicators/"],
	             "_archive/indicators/ holds 1 deep dive(s), but there is no sector master _archive/register.yml; they are not read.", fixed = TRUE)
	unlink(file.path(d, "_archive"), recursive = TRUE)
	# A .yaml, and deep dives with no master, are reported where they are
	put_file(d, "cc/register.yaml", "indicators: {}")
	put_file(d, "cc/indicators/CC_ONE.yml", "metadata: {definition: x}")
	put_file(d, "aa/indicators/AA_NEW.yaml", "metadata: {definition: x}")
	f <- kind_of(reg_read(d), "register_files")
	expect_match(f$message[f$file %in% "cc/register.yaml"], "cc/register.yaml is named .yaml; the register reads .yml files only", fixed = TRUE)
	expect_match(f$message[f$file %in% "cc/indicators/"],
	             "cc/indicators/ holds 1 deep dive(s), but there is no sector master cc/register.yml; they are not read.", fixed = TRUE)
	expect_match(f$message[f$file %in% "aa/indicators/AA_NEW.yaml"], "aa/indicators/AA_NEW.yaml is named .yaml", fixed = TRUE)
	# generated/ stays in the metadata folder
	w <- reg_read(d, write = TRUE)
	expect_true(file.exists(file.path(d, "generated", "indicator_register.csv")))
	csv <- read_file(d, "generated/indicator_register.csv")
	expect_match(csv[2], ",aa/register.yml,", fixed = TRUE)
	# Only the masters may move: the register then has none in register/
	d2 <- mirror_register(local_register(), deep_dive = "register/{sector}/{code}.yml")
	z <- reg_read(d2)
	expect_identical(z$register$source_file, rep(c("aa/register.yml", "bb/register.yml"), c(4L, 3L)))
	expect_identical(z$register$deep_dive, x0$register$deep_dive)
})

test_that("a layout that is not a relative .yml template with its placeholders is a broken schema", {
	cases <- list(
		list("layout: [a, b]", "`layout` must map `master` and `deep_dive` to a path template each"),
		list("layout: {master: \"register/{sector}.yml\", other: x}", "layout: `other` is not a key of layout (master, deep_dive, compare)"),
		list("layout: {master: ~}", "layout: `master` must be one path template, such as register/{sector}.yml"),
		list("layout: {master: \"/abs/{sector}.yml\"}", "layout: `master` must be a path relative to the metadata folder, with / between its folders and no . or .. in it"),
		list("layout: {master: \"../{sector}.yml\"}", "layout: `master` must be a path relative to the metadata folder"),
		list("layout: {master: \"register\\\\{sector}.yml\"}", "layout: `master` must be a path relative to the metadata folder"),
		list("layout: {master: \"{sector}/register.yaml\"}", "layout: `master` must end in .yml"),
		list("layout: {master: \"register/{sector}/{code}.yml\"}", "layout: `master` must not have {code}: a master is the sector's"),
		list("layout: {master: \"register/all.yml\"}", "layout: `master` must have {sector} once"),
		list("layout: {master: \"register/{sektor}.yml\"}", "layout: `master`: the only placeholders are {sector} and {code}"),
		list("layout: {deep_dive: \"register/{sector}/dives.yml\"}", "layout: `deep_dive` must have {code} once"),
		list("layout: {deep_dive: \"register/{code}/{sector}.yml\"}", "layout: `deep_dive` must have {code} in the file's name: the code names its deep dive"),
		list("layout: {deep_dive: \"register/{sector}_{code}.yml\"}", "layout: `deep_dive` must have {sector} and {code} in different parts of the path"),
		list("layout: {deep_dive: \"{sector}/{code}.yml\"}", "layout: `deep_dive` matches register/_schema.yml too, which would be read as a deep dive; give the deep dives a folder or a file name of their own"),
		list("layout: {master: \"{sector}/register.yml\", deep_dive: \"{sector}/{code}.yml\"}", "layout: `deep_dive` matches a master's path too, so the masters would be read as deep dives"),
		list("layout: {master: \"m/{sector}.yml\", deep_dive: \"m/{sector}/../{code}.yml\"}", "layout: `deep_dive` must be a path relative to the metadata folder"),
		# A template that fits a file the register keeps for something else
		list("layout: {master: \"{sector}.yml\", deep_dive: \"dives/{sector}/{code}.yml\"}", "layout: `master` matches run_plan.yml too, which would be read as a sector master; give the masters a folder or a file name of their own"),
		list("layout: {master: \"register/_{sector}.yml\"}", "layout: `master` matches register/_schema.yml too, which would be read as a sector master"),
		list("layout: {master: \"{sector}/_schema.yml\", deep_dive: \"d/{sector}/{code}.yml\"}", "layout: `master` matches register/_schema.yml too"),
		# A path no file can have, or that never matches
		list("layout: {master: \" register/{sector}.yml\"}", "layout: `master` must have no space at the start or the end of the path or of a folder's name"),
		list("layout: {master: \"register /{sector}.yml\"}", "layout: `master` must have no space at the start or the end of the path or of a folder's name"),
		list("layout: {master: \"reg*?/{sector}.yml\"}", "layout: `master` must not have any of < > : \" | ? *"),
		list("layout: {master: \"C:x/{sector}.yml\"}", "layout: `master` must not have any of < > : \" | ? *"),
		list("layout: {master: \"m/{sector}/.yml\", deep_dive: \"d/{sector}/{code}.yml\"}", "layout: `master` must name the file before its .yml")
	)
	for (cs in cases) {
		d <- local_register()
		add_field(d, cs[[1]])
		e <- tryCatch(reg_read(d), error = function(e) e)
		expect_s3_class(e, "error")
		m <- conditionMessage(e)
		expect_match(m, "The register's schema is broken, so the register was not read: register/_schema.yml\n", fixed = TRUE)
		expect_match(m, cs[[2]], fixed = TRUE)
		expect_false(inherits(e, "dw_register_error"))
	}
	# The default layout, written out, changes nothing
	d <- local_register()
	add_field(d, c("layout:", "  master: \"register/{sector}.yml\"", "  deep_dive: \"register/{sector}/{code}.yml\""))
	x <- reg_read(d)
	expect_identical(x$register, reg_read(local_register())$register)
	# Text that a regular expression would read otherwise is taken as written
	d <- mirror_register(local_register(), master = "meta (v1.0)+[x]/{sector}.reg.yml", deep_dive = "dives/s_{sector}/dd.{code}.yml")
	put_file(d, "meta (v1x0)+[x]/zz.reg.yml", "indicators: {}")
	put_file(d, "dives/s_aa/ddXAA_TWO.yml", "metadata: {definition: x}")
	x <- reg_read(d)
	expect_identical(.dw_register_load(d, check_generated = FALSE)$masters$file, c("meta (v1.0)+[x]/aa.reg.yml", "meta (v1.0)+[x]/bb.reg.yml"))
	expect_identical(x$register$deep_dive[x$register$indicator == "AA_TWO"], "dives/s_aa/dd.AA_TWO.yml")
})

test_that("with no layout: the register is read and reported as it was before the option", {
	# A folder under register/ whose name starts with _ : its deep dives have no master, and a .yaml is named
	d <- local_register()
	put_file(d, "register/_archive/ZZ_OLD.yml", "metadata: {definition: x}")
	put_file(d, "register/_archive/ZZ_OLD2.yaml", "metadata: {definition: x}")
	put_file(d, "register/_notes.yaml", "a: 1")
	put_file(d, "register/_notes.yml", "a: 1")
	f <- kind_of(reg_read(d), "register_files")
	expect_match(f$message[f$file %in% "register/_archive/"],
	             "register/_archive/ holds 1 deep dive(s), but there is no sector master register/_archive.yml; they are not read.", fixed = TRUE)
	expect_match(f$message[f$file %in% "register/_archive/ZZ_OLD2.yaml"], "register/_archive/ZZ_OLD2.yaml is named .yaml", fixed = TRUE)
	expect_match(f$message[f$file %in% "register/_notes.yaml"], "register/_notes.yaml is named .yaml", fixed = TRUE)
	expect_false(any(f$file %in% "register/_notes.yml"))
	expect_identical(.dw_register_load(d, check_generated = FALSE)$masters$sector, c("aa", "bb"))
	# The summary names register/, where the masters are; with a layout, the metadata folder
	m <- testthat::capture_messages(suppressWarnings(dw_indicator_register(local_register(), verbose = TRUE)))
	expect_match(m[1], "/register: 2 sector master(s), 7 indicator(s), 3 with a deep dive.", fixed = TRUE)
	d <- mirror_register(local_register())
	m <- testthat::capture_messages(suppressWarnings(dw_indicator_register(d, verbose = TRUE)))
	expect_match(m[1], ": 2 sector master(s), 7 indicator(s), 3 with a deep dive.", fixed = TRUE)
	expect_no_match(m[1], "/register: 2 sector master(s)", fixed = TRUE)
})

test_that("a layout's fixed names are matched as spelled, on every file system", {
	# Windows and macOS open cc/register.yml for cc/REGISTER.YML; Linux does not.
	# The register must be the same on all three, so the name is read from the folder.
	d <- mirror_register(local_register())
	put_file(d, "cc/REGISTER.YML", "indicators: {CC_ONE: {name: x, status: active}}")
	put_file(d, "dd/Register.YAML", "indicators: {}")
	put_file(d, "ee/register.yml", "indicators: {EE_ONE: {name: x, status: active}}")
	put_file(d, "ee/Indicators/EE_ONE.yml", "metadata: {definition: x}")
	x <- reg_read(d)
	expect_identical(.dw_register_load(d, check_generated = FALSE)$masters$sector, c("aa", "bb", "ee"))
	expect_false("CC_ONE" %in% x$register$indicator)
	expect_true(is.na(x$register$deep_dive[x$register$indicator == "EE_ONE"]))
	f <- kind_of(x, "register_files")
	expect_true("dd/Register.YAML" %in% f$file)
	expect_match(f$message[f$file %in% "dd/Register.YAML"], "dd/Register.YAML is named .yaml", fixed = TRUE)
	# With no layout too: register/ is the folder's name, and a master's extension is .yml
	d <- local_register()
	put_file(d, "register/CC.YML", "indicators: {CC_ONE: {name: x, status: active}}")
	expect_identical(.dw_register_load(d, check_generated = FALSE)$masters$sector, c("aa", "bb"))
})

test_that("a path that fits both of a layout's templates is read as the master, and said", {
	# m/xray.yml is sector xray's master; it is also sector m's deep dive of code ray
	d <- mirror_register(local_register(), master = "m/{sector}.yml", deep_dive = "{sector}/x{code}.yml")
	put_file(d, "m/xray.yml", "indicators: {XR_ONE: {name: x, status: active}}")
	x <- reg_read(d)
	expect_true("XR_ONE" %in% x$register$indicator)
	f <- kind_of(x, "register_files")
	expect_match(f$message[f$file %in% "m/xray.yml"],
	             "m/xray.yml is a sector master, and its path fits the layout's `deep_dive` too; it is read as the master only. Change `layout:` in register/_schema.yml so that no path fits both.",
	             fixed = TRUE)
	expect_false(any(grepl("holds 1 deep dive", f$message, fixed = TRUE)))
})

# The fixture register with register/ (and generated/, when there is one) in _system/
system_register <- function(d) {
	dir.create(file.path(d, "_system"))
	for (f in intersect(c("register", "generated"), list.files(d))) {
		stopifnot(file.rename(file.path(d, f), file.path(d, "_system", f)))
	}
	d
}
COMPARE <- c("layout:", "  compare: \"_system/{sector}/compare_with_sources.csv\"")

test_that("register/ and generated/ can sit in _system/: the same register, findings and tables", {
	d0 <- local_register()
	x0 <- reg_read(d0, write = TRUE)
	d <- system_register(local_register())
	x <- reg_read(d, write = TRUE)
	same <- setdiff(names(x$register), c("source_file", "deep_dive"))
	expect_identical(x$register[same], x0$register[same])
	expect_identical(x$register$source_file, paste0("_system/", x0$register$source_file))
	expect_identical(x$counts, x0$counts)
	expect_identical(x$written, paste0("_system/generated/", TABLES))
	expect_false(dir.exists(file.path(d, "generated")))
	for (f in c("metadata_completeness.csv", "downstream_differences.csv")) {
		expect_identical(read_file(d, paste0("_system/generated/", f)), read_file(d0, paste0("generated/", f)))
	}
	expect_match(paste(read_file(d, "_system/generated/register.schema.json"), collapse = "\n"),
	             "Made from _system/register/_schema.yml by", fixed = TRUE)
	# A second write changes nothing, and the check finds the tables up to date
	expect_identical(reg_read(d, write = TRUE)$written, character(0))
	expect_identical(unname(reg_read(d)$counts["generated"]), 0L)
	# An empty register/ left behind by the move does not hide the register
	dir.create(file.path(d, "register"))
	expect_identical(reg_read(d)$register, x$register)
	# The messages name the folders where they are
	put_file(d, "_system/generated/indicator_register.csv", "changed")
	w <- testthat::capture_warnings(dw_indicator_register(d, verbose = FALSE))
	w <- w[grepl("out of date", w, fixed = TRUE)]
	expect_match(w, "_system/generated/indicator_register.csv is out of date", fixed = TRUE)
	expect_match(w, "then commit _system/generated/.", fixed = TRUE)
	expect_no_match(w, "[^/]generated/")
	m <- testthat::capture_messages(suppressWarnings(dw_indicator_register(d, verbose = TRUE)))
	expect_match(m[1], "/_system/register: 2 sector master(s)", fixed = TRUE)
})

test_that("two registers stop the call, and so does none", {
	d <- system_register(local_register())
	put_file(d, "register/_schema.yml", read_file(d, "_system/register/_schema.yml"))
	expect_error(reg_read(d), "There are two registers in .*register/_schema.yml and _system/register/_schema.yml")
	d2 <- withr::local_tempdir()
	expect_error(reg_read(d2), "There is no register/ folder in .*, nor in its _system/ folder")
	dir.create(file.path(d2, "_system"))
	expect_error(reg_read(d2), "There is no register/ folder")
	# A folder with no schema is named where it is
	dir.create(file.path(d2, "_system", "register"))
	expect_error(reg_read(d2), "_system/register/_schema.yml", fixed = TRUE)
})

test_that("with _system/, the layout can put the sectors' files beside it", {
	d <- system_register(mirror_register(local_register()))
	x <- reg_read(d, write = TRUE)
	expect_identical(x$register$source_file, rep(c("aa/register.yml", "bb/register.yml"), c(4L, 3L)))
	expect_identical(x$counts, reg_read(local_register(), write = TRUE)$counts)
	expect_false("_system" %in% .dw_register_load(d, check_generated = FALSE)$masters$sector)
	# The schema's own path stays reserved where it is
	d <- system_register(local_register())
	put_file(d, "_system/register/_schema.yml",
	         c(read_file(d, "_system/register/_schema.yml"), "layout:", "  deep_dive: \"_system/{sector}/_{code}.yml\""))
	expect_error(reg_read(d), "matches _system/register/_schema.yml too", fixed = TRUE)
})

test_that("the layout's compare gives each sector a table of every compared field", {
	d <- system_register(local_register())
	schema <- "_system/register/_schema.yml"
	x0 <- reg_read(d, write = TRUE)
	put_file(d, schema, c(read_file(d, schema), COMPARE))
	# Asked for and not written yet: reported as the other tables are
	f <- kind_of(reg_read(d), "generated")
	expect_setequal(f$file, paste0("_system/", c("aa", "bb"), "/compare_with_sources.csv"))
	expect_match(f$message[1], "is missing: dw_indicator_register(write = TRUE) writes it", fixed = TRUE)
	x <- reg_read(d, write = TRUE)
	expect_setequal(x$written, f$file)
	expect_identical(x$differences, x0$differences)
	expect_identical(x$findings, x0$findings)
	tab <- lapply(c(aa = "aa", bb = "bb"), function(s)
		utils::read.csv(file.path(d, "_system", s, "compare_with_sources.csv"), colClasses = "character", na.strings = character(0)))
	for (s in names(tab)) {
		expect_identical(names(tab[[s]]), .dw_reg_compare_cols)
		reg <- x$register[x$register$sector == s, ]
		expect_setequal(unique(tab[[s]]$INDICATOR), reg$indicator)
		# One row per indicator and compared field, whatever the result
		expect_false(anyDuplicated(tab[[s]][c("INDICATOR", "FIELD", "TARGET")]) > 0L)
		expect_identical(length(unique(table(tab[[s]]$INDICATOR))), 1L)
		expect_true(all(tab[[s]]$RESULT %in% c("same", "differs", "register only", "target only", "not set", "cut short", "not published")))
	}
	# The rows that differ are the ones of downstream_differences.csv
	all <- do.call(rbind, tab)
	all <- all[all$RESULT %in% c("differs", "register only", "target only"), ]
	expect_identical(all$INDICATOR, x$differences$INDICATOR)
	expect_identical(all$FIELD, x$differences$FIELD)
	expect_identical(all$RESULT, x$differences$DIFFERENCE)
	expect_identical(sub("[.].*", "", all$TARGET), x$differences$TARGET)
	expect_identical(all$REGISTER_VALUE, x$differences$REGISTER_VALUE)
	expect_identical(all$TARGET_VALUE, x$differences$TARGET_VALUE)
	# A sector's whole table, as written
	expect_identical(read_file(d, "_system/aa/compare_with_sources.csv"), c(
		"INDICATOR,FIELD,TARGET,REGISTER_VALUE,TARGET_VALUE,RESULT",
		'AA_NEW,name,codelist.INDICATOR_NAME,,,not published',
		'AA_NEW,production.aggregation.method,rdm.aggregation_method,,,not published',
		'AA_NEW,metadata.definition,rdm.definition,,,not published',
		'AA_NEW,rbm.sp_indicator,rdm.sp_indicator,,,not published',
		'AA_NEW,flags.is_sdg,rdm.is_sdg,,,not published',
		'AA_OLD,name,codelist.INDICATOR_NAME,"Example indicator, old","Example indicator, old",same',
		'AA_OLD,production.aggregation.method,rdm.aggregation_method,,,not set',
		'AA_OLD,metadata.definition,rdm.definition,,,not set',
		'AA_OLD,rbm.sp_indicator,rdm.sp_indicator,,,not set',
		'AA_OLD,flags.is_sdg,rdm.is_sdg,,,not set',
		'AA_ONE,name,codelist.INDICATOR_NAME,Example indicator one,Example indicator one,same',
		'AA_ONE,production.aggregation.method,rdm.aggregation_method,Weighted average,Weighted average,same',
		'AA_ONE,metadata.definition,rdm.definition,"Share of the example population with the example characteristic, measured in the example survey.",Share of the example population with the example...,cut short',
		'AA_ONE,rbm.sp_indicator,rdm.sp_indicator,2.2,2.2,same',
		'AA_ONE,flags.is_sdg,rdm.is_sdg,true,true,same',
		'AA_TWO,name,codelist.INDICATOR_NAME,Example indicator two,Example indicator two,same',
		'AA_TWO,production.aggregation.method,rdm.aggregation_method,,,not set',
		'AA_TWO,metadata.definition,rdm.definition,,,not set',
		'AA_TWO,rbm.sp_indicator,rdm.sp_indicator,1.10,1.10,same',
		'AA_TWO,flags.is_sdg,rdm.is_sdg,false,false,same'))
	one <- do.call(rbind, tab)
	expect_true("cut short" %in% one$RESULT[one$INDICATOR == "AA_ONE"])
	expect_true(all(one$RESULT[one$INDICATOR == "AA_NEW"] == "not published"))
	# A sector whose master is gone: its table is reported, one put away is not
	d2 <- local_register()
	add_field(d2, c("layout:", "  compare: \"{sector}/c.csv\""))
	reg_read(d2, write = TRUE)
	put_file(d2, "_old/c.csv", read_file(d2, "bb/c.csv"))
	put_file(d2, "zz/c.csv", "not,a,comparison")
	unlink(file.path(d2, "register", "bb.yml"))
	reg_read(d2, write = TRUE)
	f <- kind_of(reg_read(d2), "generated")
	expect_identical(f$file, "bb/c.csv")
	expect_match(f$message, "bb/c.csv is a comparison table, but there is no sector master register/bb.yml", fixed = TRUE)
	w <- testthat::capture_warnings(dw_indicator_register(d2, verbose = FALSE))
	expect_match(w[grepl("bb/c.csv", w, fixed = TRUE)], "delete a table that has no sector, then commit the tables", fixed = TRUE)
	put_file(d2, "register/bb.yml", "indicators: [")
	expect_identical(nrow(kind_of(reg_read(d2), "generated")[kind_of(reg_read(d2), "generated")$file == "bb/c.csv", ]), 0L)
	# Up to date, then out of date
	expect_identical(unname(reg_read(d)$counts["generated"]), 0L)
	put_file(d, "_system/aa/compare_with_sources.csv", c(paste(.dw_reg_compare_cols, collapse = ","), "x,x,x,x,x,x"))
	expect_identical(kind_of(reg_read(d), "generated")$file, "_system/aa/compare_with_sources.csv")
	expect_identical(reg_read(d, write = TRUE)$written, "_system/aa/compare_with_sources.csv")
	# A master that does not parse leaves its table alone
	before <- read_file(d, "_system/aa/compare_with_sources.csv")
	put_file(d, "_system/register/aa.yml", "indicators: [")
	expect_false(any(grepl("_system/aa/", reg_read(d, write = TRUE)$written, fixed = TRUE)))
	expect_identical(read_file(d, "_system/aa/compare_with_sources.csv"), before)
})

test_that("compare never writes over another file, and a wrong template is a broken schema", {
	d <- local_register()
	add_field(d, c("layout:", "  compare: \"{sector}/notes.csv\""))
	put_file(d, "bb/notes.csv", c("mine", "1"))
	expect_error(reg_read(d, write = TRUE), "bb/notes.csv exists and is not a comparison table, so nothing was written")
	expect_identical(read_file(d, "bb/notes.csv"), c("mine", "1"))
	expect_false(file.exists(file.path(d, "aa", "notes.csv")))
	expect_false(dir.exists(file.path(d, "generated")))
	# Also when the file has the name of one of the tables in generated/
	d <- local_register()
	add_field(d, c("layout:", "  compare: \"out/{sector}/indicator_register.csv\""))
	put_file(d, "out/aa/indicator_register.csv", "mine")
	expect_error(reg_read(d, write = TRUE), "out/aa/indicator_register.csv exists and is not a comparison table")
	expect_identical(read_file(d, "out/aa/indicator_register.csv"), "mine")
	d <- system_register(local_register())
	put_file(d, "_system/register/_schema.yml", c(read_file(d, "_system/register/_schema.yml"), "layout:",
	                                              "  compare: \"{sector}/downstream_differences.csv\""))
	put_file(d, "aa/downstream_differences.csv", "mine")
	expect_error(reg_read(d, write = TRUE), "aa/downstream_differences.csv exists and is not a comparison table")
	expect_identical(read_file(d, "aa/downstream_differences.csv"), "mine")
	# A folder there, or an emptied table
	d <- local_register()
	add_field(d, c("layout:", "  compare: \"{sector}/c.csv\""))
	dir.create(file.path(d, "aa", "c.csv"), recursive = TRUE)
	expect_error(reg_read(d, write = TRUE), "[cso_toolkit.dw_indicator_register]", fixed = TRUE)
	unlink(file.path(d, "aa"), recursive = TRUE)
	dir.create(file.path(d, "aa"))
	file.create(file.path(d, "aa", "c.csv"))
	expect_error(reg_read(d, write = TRUE), "a comparison table that was damaged .*, delete it")
	for (cs in list(
		list("Generated/{sector}_register.csv", "`compare` matches generated/indicator_register.csv too"),
		list("compare.csv", "`compare` must have {sector} once"),
		list("{sector}/{code}.csv", "`compare` must not have {code}"),
		list("{sector}/compare.yml", "`compare` must end in .csv"),
		list("../{sector}.csv", "`compare` must be a path relative to the metadata folder"),
		list("generated/{sector}_register.csv", "`compare` matches generated/indicator_register.csv too"),
		list("reference/{sector}_unicef_indicator.csv", "`compare` matches reference/cl_unicef_indicator.csv too"))) {
		d <- local_register()
		add_field(d, c("layout:", sprintf("  compare: \"%s\"", cs[[1]])))
		expect_error(reg_read(d), cs[[2]], fixed = TRUE)
	}
})
