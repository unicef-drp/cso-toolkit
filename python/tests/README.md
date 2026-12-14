# python/tests — the Python package's tests

- `test_<area>.py` — one file per function or area, named after its R mirror
  in `r/tests/testthat/`.
- `cso_test_helpers.py` — the helpers the files share: `git()`,
  `fixture_path()`, `fixture_bytes()`, `assert_envelope()` and the API-surface
  helpers. Import them
  with `from cso_test_helpers import ...`.
- `test_options.py` — runs the options tables in
  `conformance/fixtures/options/` (one row per argument setting); R's
  `test-options.R` runs the same rows.
- `conftest.py` — restores the session state after every test, and keeps
  pytest out of `manual/`.
- `manual/` — scripts run by hand (a smoke test and the error-envelope check).

The tests read the shared fixtures in `conformance/fixtures/` directly.

Run from the repository root, with the package importable (for example
`pip install -e "python/[yaml,excel,parquet,http,test]"`):
`python -m pytest python/tests`.
CI also measures line and branch coverage and fails below the floor in
`tools/coverage_floors.json`; see the handbook's testing chapter.

The layout, the shared fixtures and the rules for a new test are in the
handbook chapter [How the tests are organised](../../book/chapters/testing.qmd).
