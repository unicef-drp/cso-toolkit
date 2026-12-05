# Unit-test alignment audit: APIs, aggregation, vendoring, script tooling

Code as of `develop` at 8eb2400 (after #285), read on 2026-12-05. Read-only audit: nothing was changed and no tests were run. Two source divergences (marked "read from code") were not executed: no Python with pandas was available.

Conventions
- R test paths are relative to `r/tests/testthat/`, Python to `python/tests/`, Stata to `stata/tests/`. `file:N` is the line of the `test_that(` / `def test_`.
- `—` = the language does not have the function (per `book/_generated/parity-functions.md`). `MISSING` = it has the function but no unit test checks the behaviour. `n/a` = the behaviour exists in one language only by design (e.g. a Python-only parameter).
- "Parity case" = a `conformance/cases/*.json` case that checks the behaviour (separate layer). A behaviour covered only by a case is still listed as MISSING in the unit columns.
- Stata has only `dw_require_no_api` in this scope; every other function here is `—` in Stata. There is no Stata unit test for it (no `stata/tests/` file mentions it).
- `python/tests/manual/` is excluded from pytest (`conftest.py: collect_ignore = ["manual"]`). Checks that exist only there are noted as "manual only" and count as MISSING.

---

## 1. Per-function tables

### dw_api_fetch (R, Python; Stata `—`, its guard is `dw_require_no_api`, below)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Unsupported `api` is refused with the envelope | test-dw_api.R:4 | MISSING | — | — |
| Reviewer mode, no cache: refused with the lockout envelope | test-dw_api.R:18 | test_dw_api_csv.py:87 (only checks PermissionError, not the message) | — | reviewer_refuses_api |
| Reviewer refusal does not call a profile's `dw_require_no_api` (#190) | test-dw_api.R:18 (lines 35-40) | n/a | — | — |
| Reviewer reason says "refresh requested" vs "cache missing" | test-dw_api.R:120 | test_dw_api_fixes_240.py:67 | — | — |
| `api="csv"` reaches the fetcher, not the unsupported guard | test-dw_api.R:67 | test_dw_api_csv.py:50 | — | — |
| `csv` is in the dispatch table with ext `csv` | test-dw_api.R:54 (ext only) | test_dw_api_csv.py:45 | — | — |
| Producer, cache missing: fetches, writes the cache and the `.provenance.json` sidecar | test-dw_api.R:99 (sidecar read at the end) | test_dw_api_csv.py:74 | — | — |
| Producer, cache present, no refresh: cache hit, not replaced | test-dw_api.R:99 | test_dw_api_csv.py:74; test_dw_api_refresh.py:48 | — | — |
| `refresh=TRUE` replaces an existing cache (overwrite gate passed) | test-dw_api.R:99 | test_dw_api_refresh.py:48; test_dw_api_csv.py:74 | — | — |
| `refresh_flag` recorded in provenance | test-dw_api.R:99 (line 117) | MISSING | — | — |
| Sandbox cache missing, canonical cache present: read from canonical, no fetch | MISSING | MISSING | — | — |
| Multi-producer refresh over another user's cache keeps `previous_fetch`, logs the user | test-dw_project.R:423 | test_dw_project.py:301 | — | — |
| `metadata=` merged into provenance | MISSING | MISSING | — | — |
| `ext=` override changes the cache path | MISSING | MISSING | — | — |
| Per-API default extension (http/github_raw/json_get/wb_indicators) | test-dw_api.R:54 (`rds`) | MISSING (manual only: smoke_test.py:267, `pkl`) | — | — |
| `teamsRawData` / `teamsRawDataCanonical` unset: refused with the envelope | MISSING | MISSING | — | — |
| Secret-looking `fetch_args` (token, headers, api_key) redacted in provenance | MISSING (R has no redaction: `fetch_args = args` is written verbatim, dw_api.R:305) | MISSING (manual only: smoke_test.py:202) | — | — |
| Fetcher TypeError/KeyError re-raised as RuntimeError with the envelope | n/a | MISSING | — | — |
| `timeout=` passes through to the HTTP call | n/a | test_dw_api_fixes_240.py:47 | — | — |
| `takeover=` forwarded to dw_save | MISSING | MISSING | — | — |

### Per-API fetchers (internal, behind dw_api_fetch)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| csv fetcher parses a CSV into a frame | test-dw_api.R:84 | test_dw_api_csv.py:58 | — | — |
| csv fetcher passes reader options (`sep=`) | MISSING | test_dw_api_csv.py:67 | — | — |
| csv over http(s) goes through the HTTP wrapper | n/a | test_dw_api_fixes_240.py:25 (implicit, via timeout capture) | — | — |
| Each HTTP fetcher has a default timeout and honours an override | n/a | test_dw_api_fixes_240.py:25 | — | — |
| uis: query keys and values URL-encoded (B4) | MISSING (the file header of test-dw_api.R claims it, no test does it) | MISSING | — | — |
| uis: unwraps `records`; non-tabular body refused | MISSING | MISSING | — | — |
| sdmx: `version` without `AGENCY,FLOW,VERSION` warns | n/a | test_dw_api_fixes_240.py:93 | — | — |
| sdmx_codelist: reshaped to code/name/description (description variants) | MISSING | MISSING | — | — |
| wb: long wbstats layout (iso3c, country, date, indicator) | n/a (wbstats native) | test_dw_api_fixes_240.py:129 | — | — |
| unsd_sdg: form body; empty `series_codes` refused | MISSING | MISSING | — | — |
| github_raw: dispatch on csv/tsv/json/text; `path` required | MISSING | MISSING | — | — |
| json_get: invalid JSON refused with the envelope | MISSING | MISSING | — | — |
| HTTP errors translated (timeout / connection / status) | n/a | MISSING | — | — |
| ilo: provider fixed to ILO; wb_indicators | MISSING | MISSING | — | — |

### dw_api_cached

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Missing cache refused with the envelope | test-dw_api.R:43 | MISSING | — | api_cached_read |
| Reads `<canonical>/_apis/<api>/<key>.<ext>` | MISSING | test_dw_api_inventory.py:39 (via read-back) | — | api_cached_read |
| Reads in reviewer mode | MISSING | MISSING | — | api_cached_read |
| Wrong `ext` refused | MISSING | MISSING | — | api_cached_read |
| Unset canonical root refused with the envelope | MISSING | MISSING | — | api_cached_read |
| Ignores a cache present only under the sandbox root | MISSING | MISSING | — | — |

### dw_api_inventory

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| `cache_key` is the name without its last extension | MISSING | test_dw_api_inventory.py:33 | — | api_inventory |
| Every listed key reads back with dw_api_cached | MISSING | test_dw_api_inventory.py:39 | — | api_inventory |
| Sidecars and dotfiles are not listed | MISSING | test_dw_api_inventory.py:45 | — | api_inventory |
| `fetched_at` from sidecar `metadata.fetched_at` | MISSING | test_dw_api_inventory.py:45 | — | api_inventory |
| `fetched_at` falls back to `written_at` | MISSING | MISSING | — | api_inventory |
| `api=` filter | MISSING | test_dw_api_inventory.py:45 | — | api_inventory |
| Unset root / unknown api gives an empty frame | MISSING | MISSING | — | api_inventory |
| Column set (api, cache_key, ext, size_bytes, mtime, fetched_at) | MISSING | MISSING | — | api_inventory |

### dw_require_no_api (Stata only; R/Python have an internal `.dw_require_no_api` used by dw_api_fetch)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Reviewer mode: error 459 with the envelope | (via dw_api_fetch, above) | (via dw_api_fetch) | MISSING | reviewer_refuses_api |
| Producer / unset mode: returns silently, `r(dw_mode)` set | — | — | MISSING | — |
| `context()` appears in the message and in `r(context)` | — | — | MISSING | — |

### dw_pop (R, Python)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Default: latest year per country | test-dw_pop.R:31 | test_dw_pop.py:82 | — | pop_from_cache |
| `year=` filter (scalar) | test-dw_pop.R:51 | test_dw_pop.py:91 | — | pop_from_cache |
| `year=` vector; output sorted by REF_AREA | test-dw_pop.R:112 | test_dw_pop.py:107 | — | pop_from_cache |
| Sorted by TIME_PERIOD within REF_AREA | MISSING | MISSING | — | pop_from_cache (implicitly) |
| `countries=` filter (vector) | test-dw_pop.R:66 | test_dw_pop.py:97 | — | pop_from_cache |
| `countries=` scalar | MISSING | test_dw_pop.py:102 | — | — |
| Row with NA value dropped | test-dw_pop.R:31 | test_dw_pop.py:82 | — | pop_from_cache |
| Row with blank country code dropped | test-dw_pop.R:96 | MISSING | — | pop_from_cache |
| Non-numeric date / value dropped | MISSING | MISSING | — | pop_from_cache |
| Value column named after the indicator (wbgapi layout) read | MISSING | test_dw_api_fixes_240.py:139 | — | — |
| `iso2c` fallback column | MISSING | MISSING | — | — |
| Unexpected cache shape refused with the envelope | MISSING | MISSING | — | — |
| Reviewer mode, no cache: refused | test-dw_pop.R:80 (any error passes) | test_dw_pop.py:114 | — | — |
| `refresh=` / `indicator=` forwarded to dw_api_fetch | MISSING | MISSING | — | — |

### dw_regions (R only; Python `—`, Stata `—`)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Appends one row per region; country rows kept | test-dw_regions.R:41 | — | — | regions_append |
| Regional value lands in the caller's `value` column; no `Aggregate` column | test-dw_regions.R:68 | — | — | regions_append |
| Population-weighted value is correct (incl. latest-year fill) | MISSING (test-dw_regions.R:41 only checks [0,1]) | — | — | regions_append |
| Weight-column value is correct | MISSING (test-dw_regions.R:193 only counts rows) | — | — | regions_append |
| `value` colliding with a metadata column refused | test-dw_regions.R:104 | — | — | regions_append |
| Missing `by` column refused | test-dw_regions.R:128 | — | — | regions_append |
| Missing `value` column refused | test-dw_regions.R:152 | — | — | regions_append |
| Unknown weight column refused | test-dw_regions.R:213 | — | — | regions_append |
| `data` not a data frame refused | MISSING | — | — | regions_append |
| Taxonomy without recognised columns refused | MISSING | — | — | regions_append |
| Unmapped country warns (and is excluded) | test-dw_regions.R:172 (regex "taxonomy"; envelope not checked) | — | — | regions_append |
| Blank-region taxonomy rows dropped | MISSING | — | — | regions_append |
| Data without TIME_PERIOD merges population on REF_AREA only | MISSING | — | — | — |
| `method=` forwarded (e.g. `total`) | MISSING | — | — | — |
| Merged `.pop` weight column removed from output | MISSING | — | — | — |
| Reviewer mode, empty caches: refused | test-dw_regions.R:235 (any error passes) | — | — | — |

### dw_publish (R only)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Reviewer mode refused before any I/O | test-dw_publish.R:13 | — | — | publish_dry_run |
| Empty-string argument refused | test-dw_publish.R:25 | — | — | publish_dry_run |
| Omitted argument refused with the envelope (not base R) | test-dw_publish.R:39 | — | — | publish_dry_run |
| Length > 1 argument refused | test-dw_publish.R:56 | — | — | publish_dry_run |
| NULL / length-0 argument refused | MISSING | — | — | — |
| Missing file refused | test-dw_publish.R:73 | — | — | publish_dry_run |
| Folder path refused | MISSING | — | — | publish_dry_run |
| Unsupported endpoint refused | test-dw_publish.R:85 | — | — | publish_dry_run |
| Dry run returns the payload, echoes the call | test-dw_publish.R:100 | — | — | publish_dry_run |
| Payload sha256 and exact byte count | MISSING (bytes > 0 only) | — | — | publish_dry_run |
| `built_at` in UTC format | MISSING | — | — | publish_dry_run |
| `dry_run=FALSE` refused (not implemented) | test-dw_publish.R:125 | — | — | publish_dry_run |

### dw_verbosity (R only)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Sets `dw.verbose` / `dw.debug` options | test-dw-verbosity.R:31 | — | — | verbosity_options |
| Returns effective state; debug implies verbose | test-dw-verbosity.R:31 | — | — | verbosity_options |
| A NULL argument leaves that option unchanged | MISSING | — | — | verbosity_options |
| Returns invisibly | MISSING | — | — | verbosity_options |
| Internal `.dw_vd`/`.dw_v`/`.dw_d`/`.dw_msg`/`.dw_dbg` resolution | test-dw-verbosity.R:4, :14, :24 | — | — | — |

### dw_toolkit_version (R, Python)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Returns the package version (DESCRIPTION / pyproject / `__version__`) | test-dw_io-mode-contract.R:20 (hard-coded "0.13.0", not compared with DESCRIPTION) | MISSING (only key presence in test_dw_stage.py) | — | toolkit_version_stamp |
| Silent by default, debug message on `debug=TRUE` | test-dw-verbosity.R:61 | n/a | — | — |

### dw_default_unicef_allowlist and the URL freeze in dw_use

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Returns exactly the two unicef-drp patterns | MISSING (test-dw_io-default-allowlist.R:4 and :13 check non-empty and anchored) | test_dw_aliases_and_root.py:62 | — | unicef_allowlist |
| Admits raw.githubusercontent.com/unicef-drp/ | test-dw_io-default-allowlist.R:17 | MISSING | — | unicef_allowlist |
| Admits github.com/unicef-drp/ | test-dw_io-default-allowlist.R:25 | MISSING | — | unicef_allowlist |
| Rejects another org | test-dw_io-default-allowlist.R:31 | MISSING | — | unicef_allowlist |
| Rejects http://, `unicef-drp-fork`, look-alike hosts | MISSING | MISSING | — | unicef_allowlist |
| Composes with project extras | test-dw_io-default-allowlist.R:40 | MISSING | — | — |
| Empty allowlist: dw_use refuses every URL | test-dw_io-remote-freeze.R:5 | MISSING (manual only) | — | unicef_allowlist (matching only) |
| Non-matching URL: dw_use refused with the envelope | test-dw_io-remote-freeze.R:16 | MISSING (manual only) | — | — |
| Reviewer mode, URL not frozen: refused | test-dw_io-remote-freeze.R:27 | MISSING | — | — |
| Reviewer mode, frozen copy present: read | test-dw_io-remote-freeze.R:43 | MISSING | — | — |

### aggregate_data (v1; R, Python)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Means, weighted means, Pop_Covered, Country_Coverage by group and World | test-aggregate_data.R:13 | MISSING | — | aggregate_v1 |
| Coverage columns only when requested | test-aggregate_data.R:13 (names check) | MISSING | — | — |
| Multi-column `by`: every column set to "World" | MISSING | MISSING | — | — |
| Unknown `method` refused | MISSING | MISSING | — | — |
| Missing column refused | MISSING | MISSING | — | — |
| Rows with NA in `by` dropped | MISSING | MISSING | — | — |
| No unqualified dplyr/tidyr verbs | test-aggregate_data.R:5 | n/a | — | — |
| `dw_aggregate_data` alias is the same object | test-dw_aliases-v045.R:5 | test_dw_aliases_and_root.py:29 | — | — |

### aggregate_data_v2 (incl. "total"; R, Python)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| `total`: sum per group and global (with `global_label`) | test-aggregate-data-v2-total.R:6 | test_aggregate_total.py:48 | — | aggregate_total |
| `total` ignores the weight scale | test-aggregate-data-v2-total.R:23 | test_aggregate_total.py:63 | — | — |
| `total` drops NA values | test-aggregate-data-v2-total.R:50 | test_aggregate_total.py:88 | — | aggregate_total |
| `total` of an all-NA group is 0 | MISSING | test_aggregate_total.py:100 | — | — |
| `total` respects `coverage_threshold` | MISSING | test_aggregate_total.py:114 | — | — |
| `sum` is the weighted rate sum(v)/sum(w)*100 | test-aggregate-data-v2-total.R:36 | test_aggregate_total.py:75 | — | — |
| `weighted_mean` values | MISSING | MISSING | — | aggregate_weighted_mean |
| `mean` values | MISSING | MISSING | — | — |
| `proportion` values | MISSING | MISSING | — | — (no case either) |
| `Number_Affected` only for `proportion` | MISSING | MISSING | — | — |
| Unknown `method` refused | MISSING | test_aggregate_total.py:129 | — | — |
| Missing column refused with the envelope | MISSING | MISSING | — | — |
| `coverage_threshold` outside [0,1] refused | MISSING | MISSING | — | — |
| Threshold blanks group and global aggregates below it | MISSING | test_aggregate_total.py:114 (groups only) | — | — |
| `country_id` absent: warning, row-count fallback | MISSING | MISSING | — | — |
| Pop_Covered / Country_Coverage / Total_Countries values | MISSING | MISSING | — | aggregate_total (Pop_Covered) |
| `global=FALSE` omits the global row | MISSING | MISSING | — | — |
| Output-column flags (`pop.coverage`, `total.population`, ...) | MISSING | MISSING | — | — |
| Rows with NA in `by` dropped | MISSING | MISSING | — | — |
| Standalone `source()` binds `%>%` | test-standalone-pipe-binding.R:15, :35 (weak, see 4) | n/a | — | — |
| `dw_aggregate_data_v2` alias | test-dw_aliases.R:3 | test_dw_aliases_and_root.py:29 | — | — |

### apply_time_window (R, Python)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Keeps each country's latest year if inside the window | MISSING | MISSING | — | time_window_latest |
| Bounds inclusive | MISSING | MISSING | — | time_window_latest |
| Tied latest rows: first kept | MISSING | MISSING | — | time_window_latest |
| Latest year outside the window: country dropped (no fallback to older year) | MISSING | MISSING | — | time_window_latest |
| Exempt country kept outside the window | MISSING | MISSING | — | time_window_latest |
| Excluded country dropped | MISSING | MISSING | — | time_window_latest |
| Fractional years floored | MISSING | MISSING | — | — |
| Helper columns removed without dropping user columns | MISSING | MISSING | — | — |
| `dw_apply_time_window` alias | test-dw_aliases-v045.R:15 | test_dw_aliases_and_root.py:29 | — | — |

### generate_agg_footnote (R, Python)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| "N/M countries (P % population coverage)" text | MISSING | MISSING | — | agg_footnote |
| Coverage rounded half to even | MISSING | MISSING | — | agg_footnote |
| Year prefix only when both years given | MISSING | MISSING | — | agg_footnote |
| Exemptions / Exclusions suffixes only when non-empty | MISSING | MISSING | — | agg_footnote |
| verbose / debug messages | test-dw-verbosity.R:68 | n/a | — | — |
| `dw_generate_agg_footnote` alias | test-dw_aliases-v045.R:10 | test_dw_aliases_and_root.py:29 | — | — |

### dw_nestweight (R, Python)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Stratum totals preserved | test-dw_nestweight.R:1 | MISSING | — | nestweight_redistribute |
| Missing-value rows get 0; observed rows absorb the mass | test-dw_nestweight.R:16 | MISSING | — | nestweight_redistribute |
| Missing `value` column refused with the envelope | test-dw_nestweight.R:25 | MISSING | — | — |
| Missing `by` / `weight` column refused | MISSING | MISSING | — | — |
| Non-numeric weight refused | MISSING | test_dw_api_fixes_240.py:156 | — | — |
| `weight=NULL`: unit weights | MISSING | MISSING | — | nestweight_redistribute |
| `only` mask restricts eligibility | MISSING | MISSING | — | nestweight_redistribute |
| Invalid `only` (length/type) refused | MISSING | MISSING | — | — |
| NA stratum: warning, weight 0 | MISSING | MISSING | — | nestweight_redistribute (weight 0 only) |
| NA weight / all-missing stratum: weight 0 | MISSING | MISSING | — | nestweight_redistribute |
| `data` not a frame refused | MISSING | MISSING | — | — |
| `value`/`by` of length != 1 refused | MISSING | n/a (Python does not check) | — | — |
| Custom `new_weight` name | MISSING | MISSING | — | — |

### cso_toolkit_check (R, Python)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Reviewer, manifest target ahead: warning envelope pointing at sync, not pull | test-cso-toolkit-check-target.R:26 | test_cso_toolkit_check_target.py:43 | — | vendor_check_target |
| `quiet=FALSE`: boxed alert with the commands | test-cso-toolkit-check-target.R:39 | test_cso_toolkit_check_target.py:55 (border not checked) | — | — |
| `quiet=TRUE` prints nothing | MISSING (T2 is named for it, asserts nothing) | MISSING | — | — |
| `target_version` argument overrides the manifest | test-cso-toolkit-check-target.R:53 | test_cso_toolkit_check_target.py:66 | — | vendor_check_target |
| At / ahead of target, or `inrepo`: no warning | test-cso-toolkit-check-target.R:60 | test_cso_toolkit_check_target.py:73 | — | vendor_check_target |
| Reviewer without target: NULL, silent | test-cso-toolkit-check-target.R:69 | test_cso_toolkit_check_target.py:81 (silence not checked) | — | vendor_check_target |
| Producer, newer upstream: boxed notice, no warning | test-cso-toolkit-check-target.R:75 | test_cso_toolkit_check_target.py:86 | — | — |
| Producer, vendored ahead of upstream: not "behind" | test-cso-toolkit-check-target.R:86 | test_cso_toolkit_check_target.py:96 | — | — |
| Producer, behind target and upstream: warning cites target | test-cso-toolkit-check-target.R:93 | test_cso_toolkit_check_target.py:102 | — | — |
| No manifest: NULL | test-cso_toolkit_sync.R:1 | MISSING | — | vendor_check_target |
| Producer, upstream unreachable, no target: NULL | MISSING | MISSING | — | — |
| Manifest without `source:`: poll skipped | MISSING | MISSING | — | — |

### Version comparison (internal `.cso_version_behind` / `_cso_version_behind`)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Numeric, not lexical; `v` optional; pre-release not behind its release; non-version gives NA/None | test-cso-toolkit-check-target.R:15 | test_cso_toolkit_check_target.py:33 | — | version_compare |
| `.cso_tag` adds `v` once | test-cso-toolkit-check-target.R:15 | test_cso_toolkit_check_target.py:33 | — | — |
| Latest release tag picked numerically, pre-releases ignored | test-cso_toolkit_pull.R:134 | test_cso_toolkit_pull.py:169 | — | vendor_update_path |

### cso_toolkit_diff (R, Python)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Every status (changed / local_edit by edit or by list / unchanged / missing_upstream / missing_local) | test-cso_toolkit_pull.R:109 | test_cso_toolkit_pull.py:150 | — | vendor_update_path |
| Attributes: target tag, commit, sha256 formats, NA for absent | test-cso_toolkit_pull.R:109 | test_cso_toolkit_pull.py:150 | — | vendor_update_path |
| CRLF-only difference is `unchanged` | test-cso_toolkit_pull.R:109 | test_cso_toolkit_pull.py:150 | — | vendor_update_path |
| Bare version `0.2.0` gets `v` | test-cso_toolkit_pull.R:109 | test_cso_toolkit_pull.py:150 | — | — |
| Verbose summary count | test-cso_toolkit_pull.R:109 (regex "1 changed\|2 changed") | test_cso_toolkit_pull.py:150 ("2 changed") | — | — |
| No target: latest release of the clone | test-cso_toolkit_pull.R:134 | test_cso_toolkit_pull.py:169 | — | vendor_update_path |
| Reviewer without a local clone refused; with one, works; `CSO_TOOLKIT_ROOT` works | test-cso_toolkit_pull.R:144 | test_cso_toolkit_pull.py:178 | — | vendor_update_path |
| Vendored file neither .R nor .py refused | test-cso_toolkit_pull.R:159 | test_cso_toolkit_pull.py:188 | — | — |
| README.md follows the other files' folder; mixed languages refused | test-cso_toolkit_pull.R:170 | test_cso_toolkit_pull.py:198 | — | — |
| No manifest: NULL, silent | test-cso_toolkit_sync.R:13 | MISSING | — | — |
| Manifest without `source:` refused | MISSING | MISSING | — | — |
| `pulled_version` tag unreadable: differing file reported `changed` | MISSING | MISSING | — | — |
| GitHub path (clone over URL) reads the same bytes; bad tag refused | test-cso_toolkit_pull.R:432 | test_cso_toolkit_pull.py:425 | — | — |
| Temporary clones deleted | test-cso_toolkit_pull.R:432 (line 449) | MISSING | — | — |
| Real repository, network (skips offline) | test-cso_toolkit_pull.R:452 | test_cso_toolkit_pull.py:441 | — | — |

### cso_toolkit_pull (R, Python)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| `dry_run` writes nothing; `would_*` actions; kept-file warning | test-cso_toolkit_pull.R:230 | test_cso_toolkit_pull.py:258 | — | vendor_update_path |
| Writes the tag's bytes; skips local edits; keeps missing_upstream with a warning | test-cso_toolkit_pull.R:246 | test_cso_toolkit_pull.py:270 | — | vendor_update_path |
| No temporary files left | test-cso_toolkit_pull.R:246 | test_cso_toolkit_pull.py:270 | — | vendor_update_path |
| Manifest re-pinned in place (comments, unknown keys kept; commit inserted; no target_version added) | test-cso_toolkit_pull.R:246 | test_cso_toolkit_pull.py:270 | — | vendor_update_path |
| Keeps `pulled_at`; updates an existing `files:` block | test-cso_toolkit_pull.R:277 | test_cso_toolkit_pull.py:298 | — | — |
| Uncommitted changes refused; nothing written | test-cso_toolkit_pull.R:294 | test_cso_toolkit_pull.py:313 | — | vendor_update_path |
| Downgrade refused unless `allow_downgrade` | test-cso_toolkit_pull.R:306 | test_cso_toolkit_pull.py:322 | — | vendor_update_path |
| Same tag: "already at", moved-tag warning, manifest untouched | test-cso_toolkit_pull.R:323 | test_cso_toolkit_pull.py:338 | — | — |
| Missing tag refused with `fetch --tags` | test-cso_toolkit_pull.R:336 | test_cso_toolkit_pull.py:349 | — | vendor_update_path |
| Reviewer mode refused | test-cso_toolkit_pull.R:347; test-cso_toolkit_sync.R:18 | test_cso_toolkit_pull.py:356 | — | vendor_update_path |
| `confirm=TRUE` non-interactive refused before writing | test-cso_toolkit_pull.R:359 | test_cso_toolkit_pull.py:365 | — | vendor_update_path |
| `confirm=TRUE` prompts per file (diff / overwrite / skip) | test-cso_toolkit_pull.R:370 | test_cso_toolkit_pull.py:375 | — | — |
| No manifest refused with the envelope | test-cso_toolkit_sync.R:25 | MISSING | — | — |
| `target_version` omitted refused | MISSING | MISSING | — | — |
| `dry_run` skips the uncommitted-changes check | MISSING | MISSING | — | — |
| R and Python write identical bytes | n/a | test_cso_toolkit_pull.py:467 (skips without R/pkgload) | — | vendor_update_path |

### cso_toolkit_sync (R, Python)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Up to date: says so, returns NULL, writes nothing | test-cso_toolkit_pull.R:395 | test_cso_toolkit_pull.py:394 | — | vendor_update_path |
| Prints NEWS between versions, `!!` on Breaking/Changed, latest tag | test-cso_toolkit_pull.R:406 | test_cso_toolkit_pull.py:405 | — | vendor_update_path |
| Reviewer mode refused | test-cso_toolkit_pull.R:347 | test_cso_toolkit_pull.py:356 | — | vendor_update_path |
| Non-dry-run sync writes files and re-pins | MISSING | MISSING | — | — |
| Explicit `target_version` | MISSING | MISSING | — | — |
| Latest release not found refused | MISSING | MISSING | — | — |

### test_scripts (auditor; R, Python)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Clean directory: empty frame | test-test_scripts.R:1 | MISSING | — | script_rules |
| CSV read flagged | test-test_scripts.R:13 | test_test_scripts_boundary.py:32 | — | script_rules |
| HTTP call flagged | test-test_scripts.R:23 | test_test_scripts_boundary.py:32 | — | script_rules |
| Other built-in rules (R: write-csv, fread, rds, load/save, dta, xlsx, parquet, json-file, sdmx, wbstats, ilostat, download; Py: to_csv, excel, stata, to_parquet, pickle, httpx, sdmx, wbdata, urlretrieve) | MISSING | partial (read_parquet, json, urllib, wbgapi, open at test_test_scripts_boundary.py:32, test_test_scripts_open.py:29) | — | script_rules (write-csv, yaml, sdmx) |
| Look-alike calls (`my_read_csv(`, `pl.read_csv(`) not flagged | MISSING | test_test_scripts_boundary.py:44 | — | script_rules |
| String literals not flagged | MISSING | MISSING | — | script_rules |
| Comments not flagged | MISSING | test_test_scripts_open.py:39 | — | script_rules |
| `# cso-allow:` silences a rule | test-test_scripts.R:31 | test_test_scripts_open.py:39 | — | script_rules |
| `# cso-allow: a, b` (several ids) | MISSING | MISSING | — | — |
| `error_on_violation` raises the envelope | test-test_scripts.R:41 | MISSING | — | script_rules |
| A non-io/api (style) violation does not fail the audit | MISSING | test_test_scripts_custom_rules.py:45 | — | script_rules |
| Missing path refused | test-test_scripts.R:52 | MISSING | — | script_rules |
| Custom rule (named list / dict) applied | MISSING | test_test_scripts_custom_rules.py:27 | — | script_rules |
| Custom rule as `_Rule` instance | n/a | test_test_scripts_custom_rules.py:34 | — | — |
| Custom rule lacking a key refused | MISSING | test_test_scripts_custom_rules.py:39 | — | — |
| Custom rule `raw=TRUE` matched before string scrubbing | MISSING | n/a | — | — |
| `api-fromjson-url` fires on a URL literal only | test-test_scripts.R:59 | n/a | — | — |
| Ignored files / folders skipped | MISSING | MISSING | — | script_rules |
| `recursive=FALSE` | MISSING | MISSING | — | script_rules |
| Single-file path | MISSING | test_test_scripts_custom_rules.py:27 | — | script_rules |
| Output columns | MISSING | MISSING | — | script_rules |
| `dw_test_scripts` alias | test-dw_aliases-v045.R:40 | test_dw_aliases_and_root.py:29 | — | — |

### generate_markdown_report / process_all_csv_files (R, Python)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Numeric year printed as a label (2019, not 2,019) | test-generate_markdown_report.R:4 | MISSING | — | markdown_report (Year keys) |
| Statistics formatted with thousands separator | test-generate_markdown_report.R:4 | MISSING | — | — (case leaves statistics out) |
| Missing CSV refused with the envelope; no .md written | test-generate_markdown_report.R:23 | MISSING | — | markdown_report |
| Preamble counts | MISSING | MISSING | — | markdown_report |
| Variable names and types | MISSING | MISSING | — | markdown_report |
| Absent country/year/indicator column: N/A, section skipped | MISSING | MISSING | — | markdown_report |
| Absent value column: warning, summaries skipped | MISSING | MISSING | — | — |
| Output folder: default cwd; named folder (created or not) | MISSING | MISSING | — | — |
| Unparseable / non-UTF-8 CSV refused with the envelope | n/a | MISSING | — | — |
| process_all_csv_files: one report per CSV | MISSING | MISSING | — | markdown_report |
| process_all_csv_files: non-recursive, `.csv` only | MISSING | MISSING | — | — |
| Aliases `dw_generate_markdown_report`, `dw_process_all_csv_files` | test-dw_aliases-v045.R:20, :25 | test_dw_aliases_and_root.py:29 | — | — |

---

## 2. Gaps (every MISSING, ranked by risk)

Each line: function · behaviour · language(s) missing · test that would close it. "(case: X)" means a parity case covers it.

### High: guards, refusals, data loss, credentials

1. dw_api_fetch · sandbox cache missing, canonical cache present → read, no fetch · R, Py · every test sets the two roots to the same folder; set `teamsRawData` and `teamsRawDataCanonical` to different temp folders, put the cache only in the canonical one, reviewer mode, assert the frame comes back and nothing is written to the sandbox.
2. dw_api_fetch · secret `fetch_args` redacted in the provenance · Py (manual only), R (no redaction in the code) · fake fetcher called with `token="s3cret", headers={"Authorization": "x"}`; assert the sidecar's `fetch_args.token == "<redacted>"`. The R twin of this test would fail today: R writes `fetch_args` verbatim.
3. dw_use URL freeze · empty allowlist, non-matching URL, reviewer-unfrozen refusals; frozen copy read · Py · port test-dw_io-remote-freeze.R:5/:16/:27/:43 to pytest (now only in manual/smoke_test.py).
4. dw_api_cached · missing cache refused · Py (case: api_cached_read) · `pytest.raises(FileNotFoundError, match=r"\[cso_toolkit\.dw_api_cached\]")`.
5. dw_api_cached · wrong `ext` refused; unset root refused; reads in reviewer mode · R, Py (case: api_cached_read) · one test each against a temp `_apis/` folder.
6. dw_api_fetch · unset `teamsRawData` / `teamsRawDataCanonical` refused · R, Py · clear the state key, assert the envelope.
7. dw_api_fetch · unsupported `api` refused · Py · producer state, `dw_api_fetch("bogus", cache_key="x")`, assert ValueError with "Unsupported api".
8. apply_time_window · helper columns removed without dropping user columns · R, Py · input with a user column `.flag` (R drops columns starting with `.`) / `_note` (Python drops columns starting with `_`); assert it survives. Read from code: both drop it today.
9. apply_time_window · window, inclusive bounds, ties, exempt, excluded, latest-outside-window dropped · R, Py (case: time_window_latest) · there is no unit test at all in either language; one table-driven test per language.
10. apply_time_window · fractional years floored · R, Py · `TIME_PERIOD = 2019.5`; R floors it; Python casts to `Int64` first, which raises on a non-integer float (read from code, not run). Assert the floored year in both.
11. test_scripts · ignored files / folders skipped · R, Py (case: script_rules) · add a `node_modules/skip.R` and a `dw_io.R`; assert no rows. Also: both match `ignore_dirs` against the whole path, ancestors included (R `dirname(f)` parts, Python `f.parts`), so a project under a folder named `env`/`venv` (Python) or `renv` (R) is skipped entirely and reports clean (read from code). A test scanning a folder whose parent is named `env` would expose it.
12. test_scripts · `error_on_violation` raises; missing path refused; clean folder gives 0 rows · Py (case: script_rules) · three pytest cases mirroring test-test_scripts.R:41/:52/:1.
13. test_scripts · style-family violation does not fail the audit; custom rule applied; custom rule lacking a key refused · R (first two: case script_rules) · mirror test_test_scripts_custom_rules.py:27/:39/:45 in testthat.
14. cso_toolkit_pull · `target_version` omitted refused · R, Py · `cso_toolkit_pull(confirm=FALSE, toolkit_source=up)`, assert the envelope "is required".
15. cso_toolkit_diff/pull/sync · manifest without `source:` refused · R, Py · write a manifest without `source:`, assert the envelope.
16. cso_toolkit_pull · no manifest refused · Py · point `dwFunct` at an empty folder, assert the envelope.
17. cso_toolkit_sync · non-dry-run sync writes files and re-pins · R, Py · `cso_toolkit_sync(confirm=FALSE, toolkit_source=up)` from v0.1.0; assert a.R bytes and `pulled_version: "v0.10.0"`. Only `dry_run=TRUE` sync is tested.
18. cso_toolkit_sync · latest release not found refused · R, Py · mock `_cso_upstream_latest_tag` to return NULL/None with no local clone; assert the envelope.
19. aggregate_data_v2 · missing column refused; `coverage_threshold` outside [0,1] refused · R, Py · two tests per language.
20. aggregate_data_v2 · unknown `method` refused · R · `expect_error(aggregate_data_v2(..., method = "count"))`. R gives a bare `match.arg` error, not the envelope Python gives.
21. aggregate_data_v2 · `proportion` values and `Number_Affected` · R, Py · no unit test and no parity case anywhere; hand-computed 3-row example.
22. dw_nestweight · invalid `only` refused; NA stratum warns and gets 0 · R, Py · `only = TRUE` (wrong length) → error; stratum `NA` → warning + 0.
23. dw_nestweight · non-numeric weight refused · R · mirror test_dw_api_fixes_240.py:156.
24. dw_nestweight · missing `value`/`by`/`weight` column refused · Py (value), R+Py (by, weight) · KeyError with the envelope.
25. dw_nestweight · stratum totals preserved; missing rows zeroed · Py (case: nestweight_redistribute) · mirror test-dw_nestweight.R:1/:16.
26. dw_pop · unexpected cache shape refused · R, Py · cache with columns `a,b`; assert the envelope "Unexpected".
27. dw_regions · `data` not a frame refused; taxonomy without recognised columns refused · R (case: regions_append) · two testthat cases.
28. dw_publish · folder path refused; NULL / length-0 argument refused · R (folder: case publish_dry_run) · `dw_publish(path = tempdir(), ...)`; `indicator = character(0)`.
29. dw_require_no_api (Stata) · reviewer refused (case: reviewer_refuses_api); producer/unset passes silently with `r(dw_mode)`; `context()` in the message · Stata · a `test_dw_require_no_api.do` with `capture` + `_rc == 459` and a producer pass-through check. A guard that wrongly blocked producers would stop every pipeline.
30. cso_toolkit_check · producer, upstream unreachable, no target → NULL; manifest without `source:` skips the poll · R, Py · mock the upstream to NULL/None.
31. cso_toolkit_check · no manifest → NULL · Py (case: vendor_check_target).

### Medium: computed values, provenance content, fetcher shapes

32. aggregate_data_v2 · `weighted_mean` values · R, Py (case: aggregate_weighted_mean).
33. aggregate_data_v2 · `mean` values · R, Py · no case either.
34. aggregate_data_v2 · `total` all-NA group = 0; `total` with threshold · R · mirror test_aggregate_total.py:100/:114.
35. aggregate_data_v2 · threshold blanks the global row too · R, Py.
36. aggregate_data_v2 · Pop_Covered / Country_Coverage / Total_Countries values; `country_id` absent warns and falls back to row count · R, Py.
37. aggregate_data_v2 · `global=FALSE` omits the global row; output-column flags; NA `by` rows dropped · R, Py.
38. aggregate_data (v1) · values by group and World · Py (case: aggregate_v1) · mirror test-aggregate_data.R:13.
39. aggregate_data (v1) · multi-column `by` all "World"; unknown method; missing column (Python envelope vs R tidyselect error); NA `by` dropped · R, Py.
40. dw_regions · population-weighted value and latest-year fill; weight-column value · R (case: regions_append) · assert 17.5 / 13.33 as in the case notes.
41. dw_regions · no-TIME_PERIOD merge path; `method=` forwarded; `.pop` column removed; blank-region rows dropped (case) · R.
42. dw_api_fetch · `refresh_flag` in provenance · Py.
43. dw_api_fetch · `metadata=` merged; `ext=` override; `takeover=` forwarded · R, Py.
44. dw_api_fetch · per-API default extensions in the suite · Py (manual only).
45. dw_api_fetch · fetcher TypeError/KeyError re-raised as RuntimeError · Py.
46. dw_api_inventory · all eight behaviours · R (case: api_inventory) · port test_dw_api_inventory.py.
47. dw_api_inventory · `written_at` fallback; unset root / unknown api → empty; column set · Py (case: api_inventory).
48. Per-API fetchers · uis URL encoding (B4; test-dw_api.R's header claims it); uis `records` unwrap and non-tabular refusal; sdmx_codelist description variants; github_raw extension dispatch and `path` required; unsd_sdg empty codes; json_get invalid JSON; ilo provider · R, Py · mock the HTTP layer (Python `_http_call`, R `local_mocked_bindings` on `httr::GET`/`jsonlite::fromJSON`).
49. Python `_http_call` · timeout / connection / status translated to the envelope · Py.
50. dw_pop · blank country code dropped · Py (case: pop_from_cache).
51. dw_pop · wbgapi layout (value column named after the indicator) · R.
52. dw_pop · `iso2c` fallback; non-numeric date/value dropped (case); TIME_PERIOD order within country; `refresh`/`indicator` forwarded · R, Py.
53. dw_nestweight · unit weights; `only` mask; NA weight / all-missing stratum → 0 (case); not-a-frame refused; custom `new_weight`; R `value`/`by` length check · R, Py.
54. generate_markdown_report · no Python unit test at all: missing CSV refused (case), year label (case), preamble counts (case), variable types (case), absent columns → N/A (case) · Py.
55. generate_markdown_report · absent value column warns; output folder handling (Python creates it, R does not: a missing folder fails in R with a base error) · R, Py.
56. process_all_csv_files · one report per CSV (case); non-recursive, `.csv` only · R, Py.
57. dw_default_unicef_allowlist · admits the two unicef-drp hosts, rejects others · Py (case: unicef_allowlist); exact patterns · R (case); rejects http/fork/look-alike hosts · R, Py (case); composes with extras · Py.
58. dw_toolkit_version · matches the package version · Py (case: toolkit_version_stamp); R compares with a literal, not DESCRIPTION.
59. cso_toolkit_diff · `pulled_version` tag unreadable → `changed` · R, Py.
60. cso_toolkit_diff · temp clones deleted · Py.
61. cso_toolkit_diff · no manifest → NULL · Py.
62. cso_toolkit_pull · `dry_run` skips the dirty check · R, Py.
63. cso_toolkit_sync · explicit `target_version` · R, Py.
64. test_scripts · string literals not flagged (case); comments not flagged · R; several ids in one `cso-allow` · R, Py; `recursive=FALSE` (case), single-file path (case), output columns (case) · R / both; uncovered built-in rules (listed in the table) · R, Py.
65. test_scripts · R custom rule `raw=TRUE` · R.
66. test_scripts · look-alikes not flagged · R (case: script_rules covers `my_read_csv`).

### Low: wording, display, conveniences

67. cso_toolkit_check · `quiet=TRUE` prints nothing · R, Py · capture messages/log and assert empty.
68. cso_toolkit_check · Python box border; Python T6 silence · Py.
69. dw_verbosity · NULL leaves an option unchanged; returns invisibly · R (case: verbosity_options).
70. generate_agg_footnote · text, rounding, prefix, suffixes · R, Py (case: agg_footnote). Low only because the case pins the exact strings.
71. dw_pop · scalar `countries=` · R.
72. dw_api_fetch · reviewer refusal message checked in Python (only the exception type is) · Py.
73. dw_regions · unmapped-country warning has the envelope (case) · R.

---

## 3. Contradictions

No two automated unit tests assert different results for the same input. Unit test names, rule ids and error classes differ by design, for example R `io-write-csv` vs Python `io-to-csv`, or R `stop()` vs Python `PermissionError`/`ValueError`. The pull/sync, check-target and dw_pop suites are line-for-line mirrors.

One contradiction across suites (by design, but with consequences):
- `.dw_api_default_ext` for `http`, `github_raw`, `json_get`, `wb_indicators`: R asserts `"rds"` (test-dw_api.R:54, lines 57-60). Python asserts `"pkl"`, but only in `python/tests/manual/smoke_test.py:267-271`, which pytest does not run. The same `dw_api_fetch(api="http", cache_key="k")` writes `k.rds` from R and `k.pkl` from Python. A cache one language deposits for these four APIs is a miss for the other: a reviewer gets "cache missing" in the other language. Nothing tests or documents this cross-language miss.

Source divergences that no test asserts on either side (each is a latent contradiction; a mirrored test would expose it):
- Credentials: Python redacts secret-looking `fetch_args` in the provenance; R writes them verbatim (gap 2).
- apply_time_window: R floors fractional years; Python raises (gap 10). Columns dropped: R drops `.`-prefixed, Python `_`-prefixed (gap 8).
- aggregate_data_v2 unknown method: Python raises the envelope, R a bare `match.arg` error. aggregate_data v1 missing column: Python envelope, R tidyselect error.
- dw_nestweight: R refuses `value`/`by` of length != 1; Python does not check.
- generate_markdown_report: Python creates `output_path`, R does not. The parity case notes three more, left out "pending a decision": NA counted as a unique case (R) or not (Python); summary N = rows (R) vs non-missing values (Python); SD of one value NA (R) vs blank (Python).
- test_scripts: Python flags `open(p, "r")` under `io-open-write` (asserted at test_test_scripts_open.py:29); R has no `open()` rule.

---

## 4. Weak tests

- test-dw_pop.R:80 "reviewer-mode with empty cache raises the envelope": asserts only that some error occurred (`expect_s3_class(err, "error")`); the comment admits the envelope is not checked. A missing dplyr or a typo would pass.
- test-dw_regions.R:235: same pattern, any error passes.
- test-dw_regions.R:41: asserts the regional values lie in [0, 1]. An unweighted mean, or a wrong weight, also passes. Only parity case regions_append checks the weighting.
- test-dw_regions.R:193 "accepts a sector-specific weight column": asserts two regional rows exist. It passes if the weight is ignored.
- test-dw_publish.R:100: `bytes > 0` only; sha256 not checked; `toolkit` compared with the literal `"0.13.0"`.
- test-dw_io-mode-contract.R:20 (and test-dw_publish.R:100): `dw_toolkit_version()` is compared with a hard-coded `"0.13.0"`. The function itself returns a literal (r/R/dw_io.R:439). If DESCRIPTION is bumped and dw_io.R is not, the stamp drifts and both tests still pass. Comparing with `utils::packageVersion("csotoolkit")` would test the promise. Python has no unit test for it at all.
- test-standalone-pipe-binding.R:15 and :35: both evaluate a re-typed `quote()` of the guard, not the guard in aggregate_data_v2.R. Deleting or breaking the real guard leaves both green.
- test-cso-toolkit-check-target.R:26: titled "no box when quiet", but it asserts nothing about messages.
- test-cso_toolkit_sync.R:7 "returns NULL in reviewer mode (no-API rule)": `dwFunct` is not set, so the NULL comes from the missing manifest; it passes even if the reviewer branch is broken.
- test-cso_toolkit_sync.R:18 and :25: envelope prefix only; :25 does not check that the refusal is about the manifest.
- test-cso_toolkit_pull.R:109 (line 130): verbose count matched with `"1 changed|2 changed"`; Python asserts `"2 changed"`. The R regex accepts a wrong count.
- test-dw-verbosity.R:68: calls `generate_agg_footnote` and checks only the log prefix, never the returned text. There is no other unit test of the footnote text in either language.
- test-dw_api.R:67 and test_dw_api_csv.py:50 (dispatch probes): negative assertion only ("Unsupported api" not in the message). Any other failure passes; the fetcher-parse tests (:84 / :58) cover the gap.
- test_dw_api_csv.py:87: asserts `PermissionError` only; neither the envelope nor the reason is checked (R's twin checks both).
- test_dw_pop.py (fixture at :68 and :114) and test_dw_aliases_and_root.py (dw_root tests): call `_state.configure(...)` directly, with no monkeypatch or restore. They leave `dw_mode="reviewer"`, `dw_apis_allowed=False` and root paths set for later test modules, so results can depend on order.
- test_cso_toolkit_pull.py:467 (R/Python byte parity): skips when Rscript or pkgload is absent, so on a Python-only runner it never runs.
- Whole vendoring suites (test-cso_toolkit_pull.R, test_cso_toolkit_pull.py) skip when git is not installed, and the network tests (test-cso_toolkit_pull.R:452, test_cso_toolkit_pull.py:441) skip offline. This is by design, but a runner without git reports green with the vendoring path untested.
- test_test_scripts_open.py:29 (case `open(p, "r")`): asserts that a read-mode `open()` is flagged by the rule named `io-open-write`. It pins a behaviour that contradicts the rule's name, rather than testing the stated intent.
