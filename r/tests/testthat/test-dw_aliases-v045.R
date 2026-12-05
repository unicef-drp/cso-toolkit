# Tests for v0.4.5 dw_-prefixed canonical aliases (issue #42)
# These mirror the v0.4.4 pattern from test-dw_aliases.R, applied to
# the remaining 8 un-prefixed exports.

# Exported in NAMESPACE, not merely defined: testthat sees internal objects.
test_that("dw_aggregate_data is an alias of aggregate_data", {
  expect_true(all(c("dw_aggregate_data", "aggregate_data") %in% getNamespaceExports("csotoolkit")))
  expect_identical(dw_aggregate_data, aggregate_data)
})

test_that("dw_generate_agg_footnote is an alias of generate_agg_footnote", {
  expect_true(all(c("dw_generate_agg_footnote", "generate_agg_footnote") %in% getNamespaceExports("csotoolkit")))
  expect_identical(dw_generate_agg_footnote, generate_agg_footnote)
})

test_that("dw_apply_time_window is an alias of apply_time_window", {
  expect_true(all(c("dw_apply_time_window", "apply_time_window") %in% getNamespaceExports("csotoolkit")))
  expect_identical(dw_apply_time_window, apply_time_window)
})

test_that("dw_generate_markdown_report is an alias of generate_markdown_report", {
  expect_true(all(c("dw_generate_markdown_report", "generate_markdown_report") %in% getNamespaceExports("csotoolkit")))
  expect_identical(dw_generate_markdown_report, generate_markdown_report)
})

test_that("dw_process_all_csv_files is an alias of process_all_csv_files", {
  expect_true(all(c("dw_process_all_csv_files", "process_all_csv_files") %in% getNamespaceExports("csotoolkit")))
  expect_identical(dw_process_all_csv_files, process_all_csv_files)
})

test_that("dw_create_profile is an alias of create_profile", {
  expect_true(all(c("dw_create_profile", "create_profile") %in% getNamespaceExports("csotoolkit")))
  expect_identical(dw_create_profile, create_profile)
})

test_that("dw_review_profile is an alias of review_profile", {
  expect_true(all(c("dw_review_profile", "review_profile") %in% getNamespaceExports("csotoolkit")))
  expect_identical(dw_review_profile, review_profile)
})

test_that("dw_test_scripts is an alias of test_scripts", {
  expect_true(all(c("dw_test_scripts", "test_scripts") %in% getNamespaceExports("csotoolkit")))
  expect_identical(dw_test_scripts, test_scripts)
})
