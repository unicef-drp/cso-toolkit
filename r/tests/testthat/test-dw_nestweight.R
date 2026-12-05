test_that("dw_nestweight preserves stratum totals", {
  dhs <- data.frame(
    stratum   = c("A", "A", "A", "B", "B"),
    stunting  = c(1, NA, 0, 1, NA),
    hh_weight = c(10, 20, 30, 40, 60)
  )
  out <- dw_nestweight(dhs, value = "stunting", by = "stratum",
                      weight = "hh_weight", verbose = FALSE)
  orig <- tapply(dhs$hh_weight, dhs$stratum, sum)
  adj  <- tapply(out$weight_adj, out$stratum, sum)
  for (k in names(orig)) {
    expect_lt(abs(orig[[k]] - adj[[k]]), 1e-9)
  }
})

test_that("dw_nestweight zeros weights on missing-value rows", {
  d <- data.frame(s = c("X","X"), v = c(1, NA), w = c(2, 3))
  out <- dw_nestweight(d, value = "v", by = "s", weight = "w", verbose = FALSE)
  # The NA row should get weight 0; the observed row should absorb
  # the redistributed mass: 2 -> (2 + 3) = 5.
  expect_equal(out$weight_adj[is.na(out$v)], 0)
  expect_equal(out$weight_adj[!is.na(out$v)], 5)
})

test_that("dw_nestweight errors with the envelope on missing column", {
  d <- data.frame(s = c("X","X"))
  err <- tryCatch(
    dw_nestweight(d, value = "missing", by = "s", verbose = FALSE),
    error = identity
  )
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_nestweight")
})

# ---- Lined up with python/tests/test_dw_nestweight.py (QA revisit, gaps 22-25, 53) ----
#
#   s   v   w     weight_adj
#   A   1   10    15   stratum A: 60 in all, 40 on observed rows with a
#   A   NA  20     0   weight, so each such row is scaled by 1.5
#   A   0   30    45
#   B   1   40   100   B: 100 in all, 40 observed: x 2.5
#   B   NA  60     0
#   C   NA   5     0   C: no observed row, so nothing to scale: 0
#   NA  1    7     0   no stratum: 0, with a warning
#   A   2   NA     0   no weight: 0

nw_example <- function() {
  data.frame(s = c("A", "A", "A", "B", "B", "C", NA, "A"),
             v = c(1, NA, 0, 1, NA, NA, 1, 2),
             w = c(10, 20, 30, 40, 60, 5, 7, NA),
             stringsAsFactors = FALSE)
}

nw <- function(...) suppressWarnings(dw_nestweight(nw_example(), value = "v", by = "s",
                                                   verbose = FALSE, ...))

test_that("dw_nestweight redistributes within each stratum, zeroing what it cannot use", {
  out <- nw(weight = "w")
  expect_equal(out$weight_adj, c(15, 0, 45, 100, 0, 0, 0, 0))
  expect_identical(names(out), c(names(nw_example()), "weight_adj"))
  expect_identical(out[names(nw_example())], nw_example())   # input columns untouched
})

test_that("dw_nestweight warns about an NA stratum, with the envelope", {
  w <- expect_warning(dw_nestweight(nw_example(), value = "v", by = "s", weight = "w",
                                    verbose = FALSE),
                      "`s` has 1 NA stratum value(s); those rows get weight 0.", fixed = TRUE)
  expect_match(conditionMessage(w), "[cso_toolkit.dw_nestweight]", fixed = TRUE)
})

test_that("dw_nestweight uses unit weights without weight, and honours new_weight", {
  out <- nw(new_weight = "w2")
  expect_false("weight_adj" %in% names(out))
  expect_equal(out$w2, c(4 / 3, 0, 4 / 3, 2, 0, 0, 0, 4 / 3))
})

test_that("dw_nestweight's only mask narrows the rows that take the weight", {
  out <- nw(weight = "w", only = c(TRUE, TRUE, FALSE, TRUE, TRUE, TRUE, TRUE, TRUE))
  expect_equal(out$weight_adj, c(60, 0, 0, 100, 0, 0, 0, 0))
})

test_that("dw_nestweight refuses a bad only, a non-frame, a text weight and missing columns", {
  err <- expect_error(nw(weight = "w", only = TRUE), "`only` must be a logical vector", fixed = TRUE)
  expect_envelope(err, "dw_nestweight")
  err <- expect_error(nw(weight = "w", only = rep(1, 8)), "`only` must be a logical vector", fixed = TRUE)
  expect_envelope(err, "dw_nestweight")
  err <- expect_error(dw_nestweight(list(v = 1), value = "v", by = "s"), "must be a data frame", fixed = TRUE)
  expect_envelope(err, "dw_nestweight")
  d <- nw_example(); d$w <- as.character(d$w)
  err <- expect_error(dw_nestweight(d, value = "v", by = "s", weight = "w", verbose = FALSE),
                      "is not numeric", fixed = TRUE)
  expect_envelope(err, "dw_nestweight")
  for (a in list(list(value = "nope", by = "s"), list(value = "v", by = "nope"),
                 list(value = "v", by = "s", weight = "nope"))) {
    err <- expect_error(do.call(dw_nestweight, c(list(nw_example(), verbose = FALSE), a)),
                        "'nope'", fixed = TRUE)
    expect_envelope(err, "dw_nestweight")
  }
})
