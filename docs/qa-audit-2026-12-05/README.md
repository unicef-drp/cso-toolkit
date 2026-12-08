# QA audit, 5 December 2026: do the three languages' unit tests line up?

The v1.0.0 condition has two parts: every function has a parity case (done in #280–#285), and the R, Python and Stata unit tests have been revisited so that a behaviour a function promises is tested in every language that has the function. This audit is the starting point for the second part.

Each file lists, per function, the behaviours its unit tests check and which language checks each one (`file:line`), so the gaps show. `—` means the language does not have the function; `MISSING` means it has it but no unit test checks the behaviour. A behaviour covered only by a parity case in `conformance/cases/` is still listed as MISSING, with the case named.

| File | Scope | Behaviours |
|---|---|---|
| [io-core.md](io-core.md) | `dw_use`, `dw_save`, `dw_isid`, `dw_merge`, `dw_compare`, provenance, hashing, line endings, the mode contract, canonical paths and the Z: copy, aliases, git timeout | 194 |
| [projects-stages-config.md](projects-stages-config.md) | `dw_stage`, deposits, collaboration, `create_profile`, `dw_load_config`, check records, the project and sector-script generators | 217 |
| [apis-aggregation-vendoring.md](apis-aggregation-vendoring.md) | the API helpers, `dw_pop`, `dw_regions`, `dw_publish`, `dw_verbosity`, aggregation, `dw_nestweight`, vendoring, `test_scripts`, reports | 253 |

Each file ends with its gaps ranked by risk, contradictions between the languages, and weak tests (tests that would pass with the behaviour broken).

[decisions.md](decisions.md) records step 4: which behaviour holds where the languages differ, and the pull request that carries out each decision.

## How it was made

Three read-only reviewers each read every unit-test file in their scope, and the source it tests, in full. Line numbers refer to the code on `develop` at 8eb2400. The main findings below were then checked by hand against the code; two of them by running it.

## Checked findings

Bugs, fixed in the pull request that adds this audit, each with a test that fails first:

1. **R wrote API arguments to provenance unredacted.** Python's `dw_api_fetch` replaces tokens, passwords and auth headers with `"<redacted>"` in the cache's provenance; R wrote `fetch_args` as given, so a token passed to an R fetch reached the deposit's `.provenance.json`.
2. **Python wrote a compressed file's Teams mirror under the uncompressed name.** The mirror paths were worked out before `.gz` was added to the path, so a `compress = True` producer save left `canonical/…/out.csv` holding gzip bytes. (The audit expected the overwrite check to miss an existing deposit too; run, it refuses a second save, because the primary `.csv.gz` exists.) R fixed the same order in #25.
3. **Stata's reviewer guard in `dw_save` was weaker than R's and Python's.** It compared the path with each canonical root as a plain prefix, without normalising backslashes, without checking `teamsFolderCanonical`, and with no test. Writing that test found two more Stata bugs the audit had not seen:
   - **`allow_canonical_write` never worked.** It was declared as `ALLOW_CANONICAL_write`, and Stata rejects a capitalised abbreviation containing underscores, so the option stopped with r(198). Fixed in the same pull request.
   - **`dw_use, nofallback_canonical` has no effect.** Because `FALLBACK_canonical` is declared beside it, Stata reads `nofallback_canonical` as switching that option off and sets neither macro, so the fallback always runs. Left for a later step, with a test.

Confirmed and left for later steps, with where each went: R's `dw_stage` had no test of the three refusals and the failed-copy retry that Python tests (added in batch 2, #293); `apply_time_window` had no unit test beyond its alias (added in batch 5, #298); R and Python use different cache extensions for `http`, `github_raw`, `json_get` and `wb_indicators` (`.rds` and `.pkl`), so neither reads a cache the other wrote (recorded as a difference, decision 14; language-neutral files are #307). `create_profile(overwrite = FALSE)` still has no test in either language.

## Progress

The batches below record what was left for a decision when each ran. Step 4 decided all of it on 2026-12-06: see [decisions.md](decisions.md).

- **Step 1** (the fixes above): #287.
- **Step 2a, R's weak tests** (#289): every R row in the three weak-test tables is fixed, except these, left as they are:
  - the `"0.13.0"` literals in `test-dw_io-mode-contract.R` and `test-dw_publish.R`, on purpose: `tools/check_versions.py` checks them against `DESCRIPTION` at every bump, and the parity case `toolkit_version_stamp` checks the value;
  - `test-dw_save-line-endings.R:36` (L2), correct for its claim (line endings, not compression);
  - tests that skip where a tool is missing (`yaml`, `sh`, `git`, the network, `templates/` off CI): they skip rather than pass, and run wherever the tool is there;
  - Z4 (`zp.R:42-50`), which would need a mapped drive whose server is gone; no test machine has one.
- **Step 2b, Python's weak tests** (#290): every Python row is fixed, and `conftest.py` now restores the session state after each test, so none leaks into the next. Left as they are:
  - `test_test_scripts_open.py:29` flags a read-mode `open()` under the rule `io-open-write`. The rule blanks string literals before matching, so it cannot tell a read mode from a write mode; its message ("Raw open(...) for IO") covers both. Renaming the rule or making it read the mode is a code change, left for a decision;
  - `test_unc_mirror_paths.py`, which replaces the drive-to-UNC lookup on purpose;
  - G3 (`gt.py:64`) on Windows, where the mock test beside it covers the logic, and Z4 (`zp.py:55-61`);
  - tests that skip without R, `pkgload`, `git` or the network.
- **Step 2c, Stata's weak tests** (#291): every Stata row is fixed. `test_collab_guards.do` runs refused and noted writes under a text log and checks which guard fired and its text, reads steps 4 and 6's writes and lineage back, and pins step 1's exact key set; `test_config_user_block.do` step 8 checks the project name itself. The `.do` suites still run only through the local `sh tools/certify`, not CI (#133). Stata's single-producer sidecar keys differ from R's and Python's (`idvars` and `datasignature`; no `isid` or `vintage`): a format difference left for the line-up batches.
- **Step 3, the line-up batches.**
  - **Batch 1, Python's I/O guards** (#292): io-core gaps 2, 4–9, 11, 18, 19 and 20 are closed. `python/tests/test_dw_io_mode_contract.py` ports R's mode-contract and I/O guard tests, `test_dw_isid.py` ports R's `dw_isid` tests, and R and Python both check NA keys and the `written_at` format. Every ported test passed on develop: Python already behaved as R. (Gaps 3 and 17 were closed in steps 1 and 2a; gaps 1 and 10 belong to the Stata guards batch.)
  - **Batch 2, R's `dw_stage`** (#293): projects-stages-config gaps 6, 7, 29, 30 and 45 are closed (31 was closed in step 2a). `test-dw_stage.R` ports Python's tests of the three refusals, the failed-copy retry and clean-up, the Teams fallback, the sidecar's keys and formats, the size and mtime fast path, a Python-written sidecar, and `dw_use`'s `stage` and `dw_autostage`. Every ported test passed on develop: R already behaved as Python.
  - **Batch 3, the Stata guards** (#294): io-core gaps 9, 10, 13 and 26, and Stata's part of gaps 7 and 15, are closed (gap 1 was closed in step 1). Two new suites, `test_dw_use_guards.do` and `test_dw_save_contract.do`, and more checks in `test_collab_guards.do`. They fixed the `dw_use, nofallback_canonical` bug found in step 1 and found two more:
    - **`dw_use`'s Z: size check stopped the read.** It called `filesize()`, which Stata does not have, so a read of a canonical file with a Z: copy stopped with r(133) under the default `verify_z(size)`.
    - **`dw_save` cut a three-letter file name to nothing.** Its `.dta`-suffix test held for any three-letter name without one: `filename(gdp)` wrote `<path>/.dta`.

    Gap 25 (Stata `dw_compare`) is left for a later batch, with gap 12, which needs a decision first.
  - **Batch 4, the API helpers** (#296): apis-aggregation-vendoring gaps 1, 4–7, 29, 42, 43, 45–47 and 72, and Python's part of gap 2, are closed (R's part of gap 2 in step 1, gap 3 in batch 1). R's `test-dw_api-cache.R` and Python's `test_dw_api_cache.py` are twins, with the sandbox and canonical roots in different folders for the first time; Stata's `dw_require_no_api` has its own suite. Every test passed on develop. They found one more difference, added to the list below: a `metadata=` key that repeats one `dw_api_fetch` sets (`api`, `cache_key`, `fetched_at`, ...) is dropped in R and wins in Python. The per-API fetchers and Python's `_http_call` (gaps 48, 49) are left for a later batch: they need the HTTP layer mocked.
  - **Batch 5, the aggregation helpers** (#298): apis-aggregation-vendoring gaps 8–10, 19–25, 32–39 and 53 are closed, except gap 53's R check that `value` and `by` have length 1, which Python does not make (still in the source divergences). `apply_time_window`, `aggregate_data_v2`, `aggregate_data` and `dw_nestweight` have twin tests on the same hand-computed examples. They found:
    - **`apply_time_window` dropped user columns** named like its helpers: in R any name starting with `.`, in Python any starting with `_`. Fixed in both.
    - **R refused a bad `method`** (both versions) **and a missing column** (v1) without the envelope. Fixed.
    - **Python's `dw_nestweight` NA-stratum warning** lacked the envelope. Fixed.

    The first two divergences listed in #280 were decided and fixed: R's weighted mean now leaves out a row whose weight is NA, as Python's does (it gave NA); Python's `apply_time_window` now treats fractional and non-numeric years as R does (it stopped on 2019.5 and dropped an exempt country whose only year is not a number). #280's items 3 (`dw_merge` suffixes) and 4 (`dw_use` blank text cell) were left for a decision; step 4 recorded the suffixes as a difference (decision 13) and made a blank text cell missing in R too (decision 2, #310). `dw_regions` (gaps 27, 40, 41), `dw_pop` (26, 50–52) and `generate_markdown_report` (54–56) are left for a later batch.
  - **Batch 6, vendoring** (#299): apis-aggregation-vendoring gaps 14–18, 30, 31, 59–63, 67 and 68 are closed. `test-cso_toolkit_pull.R` / `test_cso_toolkit_pull.py` and `test-cso-toolkit-check-target.R` / `test_cso_toolkit_check_target.py` now check the same things in both languages:
    - the refusals: a pull without `target_version`, a manifest without `source:` (diff, pull and sync), and a sync whose latest release cannot be found;
    - a sync that writes and re-pins, and a sync to an explicit target;
    - `diff` reporting `changed` when `pulled_version` cannot be read;
    - `dry_run` skipping the uncommitted-changes check;
    - `cso_toolkit_check` with the upstream unreachable, with no `source:`, and with `quiet = TRUE`.

    Python gained the tests only R had: no manifest, temporary clones deleted, the box border, and reviewer silence. Every test passed on develop: the two languages already behaved the same. The `test_scripts` auditor (gaps 11–13, 64–66) is left for its own batch.
  - **Batch 7, the `test_scripts` auditor** (#300): apis-aggregation-vendoring gaps 11–13 and 64–66 are closed. `test-test_scripts.R` and the new `test_test_scripts.py` check the same things in both languages:
    - the seven output columns;
    - every built-in rule firing on its own call and no other, with a check that the table lists every rule;
    - look-alikes, string literals and comments not flagged;
    - `cso-allow` with several ids, and with a reason after them;
    - the ignore lists, `recursive = FALSE` and a file path;
    - `error_on_violation`, a style rule that does not fail the audit, and custom rules.

    They found three bugs, all fixed:
    - **Both languages skipped a whole project under a folder named like an ignored one.** `ignore_dirs` was matched against every folder of the full path, so a project under `renv/` (R) or `env/` / `venv/` (Python) was reported clean. Only folders below the scanned one count now.
    - **R crashed on a custom rule lacking a key**, inside `grepl()` and without the envelope. It now refuses the rule as Python does.
    - **Python's `cso-allow` read a reason after the ids as part of the last id**, so `# cso-allow: io-yaml -- the profile config` silenced nothing. It now stops at the last id, as R does.

    One difference is left as it is: R's custom rules accept `raw = TRUE`, to match before string literals are scrubbed. Python has no such option and ignores the key. The naming question for Python's `io-open-write` rule (step 2b) is also still open.
  - **Batch 8, `dw_regions`** (R only, #301): apis-aggregation-vendoring gaps 27, 41 and 73 are closed. Gap 40's weighted values were already pinned in step 2a; the latest-year fill is now tested too. `test-dw_regions.R` adds:
    - the refusals of a non-frame and of a taxonomy without recognised columns;
    - alternate taxonomy column names, with rows that have no region dropped;
    - the unmapped-country warning's envelope and count;
    - country rows unchanged and first, with no weight or `Aggregate` column added;
    - a year without population taking each country's latest;
    - the merge on `REF_AREA` alone when there is no `TIME_PERIOD`;
    - years given as text;
    - a value column other than `OBS_VALUE`, weighted by population even when the data has an unrelated `OBS_VALUE`;
    - `method` passed on to `aggregate_data_v2`.

    They found one bug: **the unmapped-country warning had no `Fix:` line**, so it fell short of the envelope. Fixed.
  - **Batch 9, `dw_pop`** (#302): apis-aggregation-vendoring gaps 26, 50–52 and 71 are closed. `test-dw_pop.R` and `test_dw_pop.py` now read the same CSV text and check:
    - rows by country, then year, whatever the cache order;
    - a scalar country, and other vector types;
    - non-numeric years and values dropped (and a blank country code, now in Python too);
    - a value column named after the indicator, and `iso2c` codes;
    - an unexpected cache shape refused with the envelope;
    - `refresh`, `indicator` and `cache_key` passed on to `dw_api_fetch`.

    They found two bugs, both fixed:
    - **R warned "NAs introduced by coercion"**, without the envelope, when a year or value in the cache was not a number. The row is still dropped, now without the warning, as in Python.
    - **Python failed with "unhashable type"** when `countries` or `year` was a numpy array or a pandas Series, for example `df["iso3"].unique()`. It now takes any list-like, as R takes any vector.
  - **Batch 10, `generate_markdown_report`** (#303): apis-aggregation-vendoring gaps 54–56 are closed. Python gains `test_generate_markdown_report.py`, and `test-generate_markdown_report.R` adds the same tests:
    - the preamble counts, the variable names and types, and the three summary sections;
    - an absent country, year or indicator column giving N/A and no section;
    - an absent value column: the warning's envelope, and no summaries;
    - the default and missing output folders;
    - `process_all_csv_files`: one report per `.csv` in the folder, not in a subfolder, and not `a.csv.bak`;
    - in Python, the missing, unparseable and non-UTF-8 CSV refusals (R already tested the missing CSV).

    They found two bugs, both fixed:
    - **R failed on a missing output folder** with "cannot open the connection". It now creates it, as Python does.
    - **The absent-value-column warning fell short of the envelope**: Python's had no prefix, and neither had a `Fix:` line. Both now list the data columns and say the same words.

    Four differences are left for a decision: the statistics' format, which the `markdown_report` parity case leaves out, and three the case records as pending: NA counted as a unique case (R) or not (Python), the summary N (rows in R, non-missing values in Python), and the SD of one value (NA in R, blank in Python).
  - **Batch 11, the per-API fetchers** (#304): apis-aggregation-vendoring gaps 48 and 49 are closed. The new twins `test-dw_api-fetchers.R` and `test_dw_api_fetchers.py` mock the HTTP layer (`local_mocked_bindings` on jsonlite, httr, readr, rsdmx and wbstats in R; `requests.get` or `_http_call` in Python) and check:
    - UIS URL encoding (B4) and vector parameters, and the `records` unwrap;
    - `sdmx_codelist`'s URL, columns, description variants and shape refusal;
    - `unsd_sdg`'s form body and its empty-codes refusal;
    - `github_raw`'s URL, extension dispatch and `path` refusal;
    - `json_get`'s refusal of a body that is not JSON;
    - `ilo`'s fixed provider and version, and `wb_indicators`;
    - in Python, the other UIS shapes and refusals, and `_http_call`'s timeout, connection and status envelopes (gap 49).

    They found these bugs, all fixed:
    - **R's UIS fetcher sent a value under the wrong key** when a parameter was a vector: `list(indicator = c("a", "b"), q = "z")` became `indicator=a&q=b&indicator=z`.
    - **R's fetchers lacked Python's refusals**: `unsd_sdg` posted an empty request for empty `series_codes`; a missing `github_raw` `path`, a `json_get` body that is not JSON, and an `sdmx_codelist` body without codelists gave bare R errors.
    - **Python's non-tabular UIS refusal gave advice that could not work** (pass `ext="pkl"`; the fetcher refuses before `ext` is used).

    Two differences are left for a decision: a UIS body that is neither `records` nor a table (R returns it as parsed, which `ext = "rds"` can cache; Python makes a dict of scalars one row and refuses anything deeper), and HTTP status errors (httr's own message in R, the envelope in Python). Spaces in a UIS query are sent as `%20` in R and `+` in Python; servers read both the same.
  - **Batch 12, Stata `dw_compare`:** io-core gap 25 is closed. The new suite `test_dw_compare.do` checks:
    - added, removed and common rows, changed cells, `r(col_changed)` and `r(col_identical)`;
    - `tol()`, and missing values (on one side a change, on both not);
    - `.dta` added to a bare name, and `valuevars()`;
    - a column on one side only;
    - the `report()` file;
    - the data in memory kept, after a comparison and after a refusal;
    - each refusal, with its return code and the envelope: a missing file (601), the same file twice (198), an id variable missing on either side (198), a `valuevars()` column missing on either side (198), ids that are not unique (459), and no value column (198).

    It found three bugs, all fixed (`dw_compare` v1.3):
    - **A column in the reference only stopped the comparison** with r(111), although the help says the columns common to both files are compared. They now are; the one-sided columns are listed and returned in `r(col_only_ref)` and `r(col_only_cur)`.
    - **`report()` wrote the Reference, Current and ID vars lines blank.**
    - **The refusals lacked the envelope**, and an id variable missing on one side was reported as "not unique" with r(111).

    Two differences from R and Python are left for a decision: Stata counts changed cells, R and Python changed rows; and R and Python fold `""`, `"NA"`, `"N/A"`, `"NULL"` and `"."` together and apply `tol` only to the columns declared numeric (default 1e-5), while Stata compares strings exactly and applies `tol()` to every numeric column (default 1e-8). Gap 12 (empty and missing inputs) also still needs a decision.

    This was the last line-up batch. Next: the decisions in step 4.
- **Step 4, the decisions:** the maintainer decided all 14 differences on 2026-12-06 ([decisions.md](decisions.md)). Eleven change code; three are recorded: R's `force` (in `dw_save()`'s help), the `dw_merge` suffixes (in `dw_merge()`'s help in both languages), and the API cache files (#307). The eleven pull requests, #309–#319, were reviewed, fixed and merged on 2026-12-06. The parity certificate for `develop` after them is `7ef6c8310896` (#332): 108 cases pass, 42 are registered gaps, and Stata's 9 suites pass. The review's minor points are in #320.

**The QA revisit is complete:** the three languages' tests line up, as far as each language has the function.

## Next steps

1. The three bug fixes above.
2. Weak tests that would pass with the behaviour broken.
3. Line-up batches, highest risk first: Python's I/O guards, R's `dw_stage`, the Stata guards, then the API and aggregation helpers, then vendoring.
4. Behaviour differences that need a decision rather than a test: decided on 2026-12-06, see [decisions.md](decisions.md), and carried out in #309–#319.

All four are done.
