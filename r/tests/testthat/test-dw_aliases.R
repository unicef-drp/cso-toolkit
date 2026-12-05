# Tests for v0.4.4 dw_-prefixed canonical aliases (issue #36 follow-up)

# Exported in NAMESPACE, not merely defined: testthat sees internal objects.
test_that("dw_aggregate_data_v2 is an alias of aggregate_data_v2", {
  expect_true(all(c("dw_aggregate_data_v2", "aggregate_data_v2") %in% getNamespaceExports("csotoolkit")))
  expect_identical(dw_aggregate_data_v2, aggregate_data_v2)
})

test_that("dw_create_sector_script is an alias of create_sector_script", {
  expect_true(all(c("dw_create_sector_script", "create_sector_script") %in% getNamespaceExports("csotoolkit")))
  expect_identical(dw_create_sector_script, create_sector_script)
})
