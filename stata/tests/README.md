# stata/tests — the Stata suites

- `test_<area>.do` — one suite per area. Each runs from the repository root,
  stops at its first failed `assert`, and ends with
  `global cert_suite_done 1`, which tells the parity certificate it ran to the
  end.
- `_helpers.do` — the programs the suites share (`_run`, `_log_has`,
  `_fixture`) and `$cso_fixtures`, the shared fixtures in
  `conformance/fixtures/`. A suite runs it after `clear all` and the adopath:
  ``run "`repo'/stata/tests/_helpers.do"``. It is not a suite.
- `child_stata_user.py` — starts a child Stata for `test_config_user_block.do`.

GitHub's runners have no Stata licence, so the suites do not run in CI.
`sh tools/certify` runs every `test_*.do` in its own batch Stata and records
the results in the parity certificate. To run one by hand, from the
repository root: `do stata/tests/test_dw_compare.do`.

The layout, the shared fixtures and the rules for a new test are in the
handbook chapter [How the tests are organised](../../book/chapters/testing.qmd).
