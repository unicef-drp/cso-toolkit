# Run the options tables in conformance/fixtures/options/ (the copy in
# fixtures/options/). Each table row calls one function with one setting of
# its arguments and states the result or the refusal; the format is in the
# table's own `format` block. Argument names in the tables are Python's: the
# table's `names` block maps them to R's. Python runs the same rows
# (python/tests/test_options.py), so a row that passes there and fails here is
# a divergence between the languages. tools/arg_coverage.py reports the
# arguments no row sets.

options_tables <- function() {
	d <- testthat::test_path("fixtures", "options")
	files <- sort(list.files(d, pattern = "\\.json$", full.names = TRUE))
	if (length(files) == 0) stop("no options tables in ", d, " (run python tools/sync_fixtures.py)", call. = FALSE)
	files
}

# A JSON array of scalars becomes a vector; an empty one an empty character
# vector; {"mask": "col"} a logical vector, TRUE where the column equals 1.
options_arg <- function(v, data) {
	if (is.list(v) && identical(names(v), "mask")) return(data[[v$mask]] == 1)
	if (is.list(v) && length(v) == 0) return(character(0))
	if (is.list(v)) return(unlist(v))
	v
}

options_same <- function(have, want) {
	if (is.null(want)) return(is.na(have))
	if (is.numeric(want)) {
		h <- suppressWarnings(as.numeric(have))
		return(!is.na(h) && abs(h - want) <= 1e-9)
	}
	!is.na(have) && identical(as.character(have), as.character(want))
}

options_check_table <- function(out, expect, where) {
	out <- as.data.frame(out, stringsAsFactors = FALSE)
	cols <- unlist(expect$columns)
	keys <- unlist(expect$keys)
	compare <- if (is.null(expect$compare)) cols else unlist(expect$compare)
	expect_identical(names(out), cols, label = paste(where, "columns"))
	expect_equal(nrow(out), length(expect$rows), label = paste(where, "rows"))
	have_keys <- do.call(paste, c(lapply(keys, function(k) as.character(out[[k]])), sep = "\r"))
	expect_false(anyDuplicated(have_keys) > 0, label = paste(where, "keys identify the rows"))
	for (w in expect$rows) {
		names(w) <- compare
		key <- paste(vapply(keys, function(k) as.character(w[[k]]), ""), collapse = "\r")
		i <- match(key, have_keys)
		expect_false(is.na(i), label = paste(where, "has output row", gsub("\r", ", ", key)))
		if (is.na(i)) next
		for (col in compare) {
			ok <- options_same(out[[col]][[i]], w[[col]])
			expect_true(ok, label = sprintf("%s row %s, %s: have %s, want %s", where,
				gsub("\r", ", ", key), col, format(out[[col]][[i]]),
				if (is.null(w[[col]])) "NA" else format(w[[col]])))
		}
	}
}

options_run_row <- function(row, rnames) {
	where <- row$id
	fn <- get(row$fn, envir = asNamespace("csotoolkit"))
	data <- NULL
	if (!is.null(row$data)) {
		data <- utils::read.csv(fixture_path(row$data), stringsAsFactors = FALSE, check.names = FALSE)
		for (from in names(row$rename)) names(data)[names(data) == from] <- row$rename[[from]]
	}
	args <- lapply(row$args, options_arg, data = data)
	hit <- names(args) %in% names(rnames)
	names(args)[hit] <- unlist(rnames[names(args)[hit]])
	if (!is.null(data)) args <- c(list(data), args)

	if (!is.null(row$error)) {
		err <- tryCatch({ suppressWarnings(suppressMessages(do.call(fn, args))); NULL },
			error = function(e) conditionMessage(e))
		expect_false(is.null(err), label = paste(where, "refuses"))
		expect_true(grepl(row$error, err %||% "", fixed = TRUE),
			label = paste0(where, ": message has '", row$error, "'; got: ", err))
		return(invisible())
	}

	ours <- character(0)
	out <- withCallingHandlers(suppressMessages(do.call(fn, args)), warning = function(w) {
		m <- conditionMessage(w)
		if (grepl("[cso_toolkit.", m, fixed = TRUE)) ours <<- c(ours, m)
		invokeRestart("muffleWarning")
	})
	if (!is.null(row$warning)) {
		expect_length(ours, 1)
		expect_true(length(ours) == 1 && grepl(row$warning, ours[[1]], fixed = TRUE),
			label = paste0(where, ": one warning with '", row$warning, "'; got: ", paste(ours, collapse = " | ")))
	} else {
		expect_identical(ours, character(0), label = paste(where, "toolkit warnings"))
	}

	if (!is.null(row$expect$value)) {
		expect_identical(out, row$expect$value, label = where)
	} else {
		options_check_table(out, row$expect, where)
	}
}

for (path in options_tables()) {
	spec <- jsonlite::fromJSON(path, simplifyVector = FALSE)
	table <- sub("\\.json$", "", basename(path))
	for (row in spec$rows) {
		local({
			row <- row
			rnames <- spec$names[[row$fn]]$r %||% list()
			test_that(paste0("options ", table, ": ", row$id), options_run_row(row, rnames))
		})
	}
}

test_that("every options table names known functions and arguments", {
	for (path in options_tables()) {
		spec <- jsonlite::fromJSON(path, simplifyVector = FALSE)
		ids <- vapply(spec$rows, `[[`, "", "id")
		expect_false(anyDuplicated(ids) > 0, label = paste(basename(path), "row ids are unique"))
		for (row in spec$rows) {
			rnames <- spec$names[[row$fn]]$r %||% list()
			fn <- get(row$fn, envir = asNamespace("csotoolkit"))
			used <- names(row$args)
			used[used %in% names(rnames)] <- unlist(rnames[used[used %in% names(rnames)]])
			expect_identical(setdiff(used, names(formals(fn))), character(0),
				label = paste0(basename(path), ":", row$id, " unknown arguments"))
			expect_true(xor(!is.null(row$error), !is.null(row$expect)),
				label = paste0(basename(path), ":", row$id, " has expect or error"))
		}
	}
})
