# QA revisit, step 4: decisions

The audit in this folder and the line-up batches of step 3 (#292–#305) left 14 behaviour differences between R, Python and Stata that a test could not settle: someone had to say which behaviour is right. The maintainer decided all 14 on 2026-12-06. This file records each decision and, once it is in, the pull request that carries it out.

"Follows" means the language changes to the other's behaviour. "Recorded" means no code changes; the difference is documented where a user meets it.

## Code changes

| # | Difference | Decision | Done in |
|---|---|---|---|
| 1 | **Reviewer re-save without `overwrite`** (audit D1). R replaces the sandbox file (`overwrite = NULL` means `TRUE` in reviewer mode); Python raises `FileExistsError`; Stata always replaces. | Python follows R. Producer saves keep `overwrite = False`. Also decided (JP, 6 Dec, on the review of #309): the reviewer default is `TRUE` for sandbox targets only, in R and Python; a canonical or Z: target needs an explicit `overwrite`, even with `allow_canonical_write = TRUE`. | #309 |
| 2 | **A blank cell in a text column** (#280, item 4). R (`fread`) reads `""`, Python missing; a literal `NA` is missing in both. R writes `NA` as a blank, so an R round trip turns `NA` into `""`. | R follows Python: a blank is missing. | #310 |
| 3 | **The current user.** Sidecars look up `USERNAME` → `LOGNAME` → `USER` → `LNAME`; the generated profiles and Stata's `dw_load_config` pick the user block by `USERNAME` → `USER` (→ `c(username)`). Stata's sidecar helper gives `""` when all are unset; R and Python fall back to the OS user. | One order everywhere: `USERNAME` → `LOGNAME` → `USER` → `LNAME` → the OS user. | #311 |
| 4 | **A `dw_api_fetch` `metadata=` key that the toolkit also sets** (`api`, `cache_key`, `fetched_at`, ...). R drops the caller's key; Python lets it win. | The toolkit's value wins in both, with a warning in the envelope. | #312 |
| 5 | **R's fetchers.** (a) A UIS body that is neither `records` nor a table: R returns it as parsed; Python refuses, pointing to `api = "json_get"`. (b) HTTP errors: R shows httr's message; Python the envelope. | R follows Python on both. | #313 |
| 6 | **`dw_compare` on empty or missing inputs** (audit gap 12, D5). R warns when one side is empty, treats a missing reference as a first deposit, and stops when both are empty. Python runs an empty side silently, and a missing reference raises from `dw_use`. Stata stops with 601 on a missing file. | Python follows R. Stata warns on an empty side and keeps 601 for a missing file. | #314 |
| 7 | **`dw_compare`'s model in Stata.** Stata counts changed cells, R and Python changed rows. R and Python fold `""`, `"NA"`, `"N/A"`, `"NULL"` and `"."` together; Stata compares strings exactly. | Stata adds `r(n_changed_rows)`, keeping `r(n_changed)` as cells, and folds the same strings. The tolerance difference is recorded: R and Python apply `tol` only to the columns declared numeric (default 1e-5), Stata to every numeric column (default 1e-8). Also recorded (JP, 6 Dec, on the review of #315): R and Python fold the key columns too, Stata merges on the keys as stored. | #315 |
| 8 | **Stata's sidecar keys.** Stata writes `idvars` and `datasignature`; R and Python write `isid`. | Stata also writes `isid`, with the same value as `idvars`, and keeps `idvars` and `datasignature`. | #319 |
| 9 | **Python's `test_scripts` rule `io-open-write`** also flags a read-mode `open()`: it blanks string literals before matching, so it cannot see the mode. | Renamed `io-open`. `# cso-allow: io-open-write` keeps working. | #316 |
| 10 | **`test_scripts` custom rules with `raw`.** R matches the line before string literals are scrubbed; Python ignores the key. | Python implements `raw = True`. | #317 |
| 11 | **`generate_markdown_report`'s statistics.** (1) Format: R gives about two significant digits (`12,346`), Python two decimals (`12,345.67`) and three significant digits below 1. (2) R counts NA as a unique case, Python does not. (3) The summary N: rows in R, non-missing values in Python. (4) The SD of one value: `NA` in R, blank in Python. | R follows Python on all four. The `markdown_report` parity case then checks the statistics too. | #318 |

## Recorded

| # | Difference | Where it is documented |
|---|---|---|
| 12 | **R's `force`** (audit D2). A non-interactive producer overwrite in R needs `force = TRUE` as well as `overwrite = TRUE`; Python and Stata replace on `overwrite` alone. | `dw_save()`'s `force` argument (R help). |
| 13 | **`dw_merge` suffixes** (#280, item 3). A column in both sides that is not a key gets `.x` / `.y` in R (dplyr) and `_x` / `_y` in Python (pandas). | `dw_merge()`'s return value (R help and Python docstring). |
| 14 | **API cache files.** For `http`, `github_raw`, `json_get` and `wb_indicators`, R caches `.rds` and Python `.pkl`, so neither reads the other's cache. | Recorded here; #307 proposes language-neutral files. |
| 15 | **The git timeout in Stata** (#334, found after step 4). R and Python give each git call in `dw_save`'s multi-producer guards `CSO_GIT_TIMEOUT` seconds (60 by default, #274); a timeout counts as "not settled". Since #334 Stata asks git through `shell`, which waits for the command, and Windows has no timeout wrapper. | Recorded with phase 0 of #334, as its design proposes. Stata has no time limit; its git calls are local (`rev-parse`, `ls-files`, `diff --quiet`) with `GIT_TERMINAL_PROMPT=0` and `--no-optional-locks`, so they cannot wait on a remote, a prompt or a lock. Documented in `stata/src/_dw_git.ado`, `dw_save.sthlp`, the environment-variable table (`profiles-and-modes.qmd`) and the roles chapter; `r/tests/testthat/test-dw_git_timeout.R` (G4) checks the table. |
