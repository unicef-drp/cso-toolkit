# r/tests — the R package's tests

- `testthat.R` — the entry point `R CMD check` runs.
- `testthat/test-<area>.R` — one file per function or area. The first lines
  name the mirror in `python/tests/` and `stata/tests/`.
- `testthat/helper-*.R` — sourced by testthat before every file:
  `helper-state.R` (`local_state()`, `expect_envelope()`), `helper-git.R`
  (`test_git()`), `helper-fixtures.R` (`fixture_path()`, `fixture_bytes()`,
  `fixture_text()`), `helper-api_surface.R` (the API-surface lock),
  `helper-groupings.R`.
- `testthat/test-options.R` — runs the options tables in
  `conformance/fixtures/options/` (one row per argument setting); Python's
  `test_options.py` runs the same rows.
- `testthat/fixtures/` — a byte-for-byte copy of `conformance/fixtures/`, made
  by `python tools/sync_fixtures.py`. Do not edit it: edit
  `conformance/fixtures/` and run the tool. `sh tools/check` fails when the
  copy differs.
- `manual/` — scripts run by hand; `R CMD check` skips them (`.Rbuildignore`).

Run from the repository root: `Rscript --no-init-file -e 'devtools::test("r")'`.
CI also measures line coverage (`tools/coverage.R`) and fails below the floor
in `tools/coverage_floors.json`; see the handbook's testing chapter.

The layout, the shared fixtures and the rules for a new test are in the
handbook chapter [How the tests are organised](../../book/chapters/testing.qmd).
