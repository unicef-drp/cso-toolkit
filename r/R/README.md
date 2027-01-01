# r/R/ — R helpers

Vendored, not installed. Python siblings of every helper below live at
[`python/src/`](https://github.com/unicef-drp/cso-toolkit/tree/main/python/src/) — same behaviour contract, same path
routing, same provenance sidecars; pick the language that fits the
sector pipeline you are vendoring into.

**Core helpers (shipped in v0.1.0-rc1):**

- [`dw_io.R`](dw_io.R) — uniform read / write / compare / merge / isid helpers.
  Auto-dispatch by extension. Writes `.provenance.json` sidecars.
- [`dw_api.R`](dw_api.R) — cached API fetcher with reviewer-mode no-API
  enforcement.
- [`dw_log.R`](dw_log.R) — the run's records: `dw_log_output()` logs each
  file a step wrote, `dw_log_compare()` compares it with its canonical
  deposit; both keep a record for the run's verdict. Ported from
  DW-Production's project profile (#462).
- [`dw_run.R`](dw_run.R) — `dw_run()`, one function for every level of the
  pipeline (the whole of it, a sector, a domain, some indicators or one):
  it runs what the run plan (`run_plan.yml`) lists, logs and compares the
  outputs, and gives a verdict per node and for the run;
  `dw_run_indicators()` and `dw_run_scope()` give a step its selection.
  It reads the indicator register next to the plan (`dw_indicator_register.R`):
  its findings, the plan against it, and the node of a code that shared
  steps make. New in #462; DW-Production runs its sectors with it.
- [`dw_indicator_register.R`](dw_indicator_register.R) — the indicator
  register: `dw_indicator_register()` reads each sector's master and deep
  dives in the metadata folder's `register/`, merges the defaults, types
  every value from `register/_schema.yml`, reports what it finds by kind,
  and with `write = TRUE` rebuilds the tables in `generated/` (#462)
  and, when the schema's `layout:` asks, a comparison table per sector
  (`register/` and `generated/` may sit in a `_system/` folder);
  `dw_indicator_register_seed()` writes a sector's deep dives from a
  reference, RDM by default (#500).
- [`cso_toolkit_sync.R`](cso_toolkit_sync.R) — the vintage helpers:
  `cso_toolkit_check()` (am I behind?), `cso_toolkit_diff()`,
  `cso_toolkit_pull()` and the one-call `cso_toolkit_sync()` (latest tag,
  its NEWS, diff, pull) against the release tag pinned in your consumer's
  `.toolkit_manifest.yml`, and `cso_toolkit_update()`, the whole update of
  a repository from a new branch to the commit. Self-contained apart from
  `dw_io.R`.

**Aggregation + scaffolding helpers (added post-v0.1.0-rc1):**

- [`aggregate_data.R`](aggregate_data.R) — original `dw_aggregate_data()`
  (mean / weighted_mean, optional global aggregate, population + country
  coverage). Kept for back-compat.
- [`aggregate_data_v2.R`](aggregate_data_v2.R) — `dw_aggregate_data_v2()` with
  `weighted_mean`, `mean`, `sum`, `proportion`, `total`; coverage threshold;
  metadata columns. Also ships `dw_generate_agg_footnote()` and
  `dw_apply_time_window()`, and stubs for the old names
  `aggregate_data_v2()`, `generate_agg_footnote()` and
  `apply_time_window()`, removed in v0.20.0, which stop with a message
  naming the new ones.
- [`generate_markdown_report.R`](generate_markdown_report.R) — turn a CSV (or
  a folder of CSVs) into a Markdown descriptive-statistics report with
  variable details and optional country / year / indicator summaries.
- [`create_sector_script.R`](create_sector_script.R) —
  `dw_create_sector_script(sector_name, sector_code, base_dir = ".", ...)`
  scaffolds a `<base_dir>/<code>/00_run_<code>.R` template with profile
  verification, logging, runtime tracking, and try-catch. Ships a
  DW-Production convenience wrapper `create_dw_sector_script()`.
- [`profile_helpers.R`](profile_helpers.R) —
  `dw_profile_create(repo_name, ...)` scaffolds a `profile_<repo>.R` template
  with the standard CSO building blocks (cross-platform user identification,
  YAML config load, optional producer / reviewer `dw_mode` block, optional
  Z: drive advisory, packages block, profile sentinel).
  `dw_profile_review(path, ...)` audits an existing profile for the same
  blocks and reports `pass` / `warn` / `fail` per check.
- [`test_scripts.R`](test_scripts.R) — `dw_test_scripts(path, ...)` recursively
  scans a directory of `.R` scripts and flags any direct call to a raw
  file-IO or external-API command that `dw_io.R` / `dw_api.R` is meant to
  wrap (e.g. `read_csv`, `saveRDS`, `httr::GET`, `rsdmx::readSDMX`,
  `wbstats::wb_data`). Per-line escape hatch via `# cso-allow: <rule-id>`;
  CI mode via `error_on_violation = TRUE`.

## How a consumer vendors these

In the consumer repo's `00_functions/R/` (Python's and Stata's copies have
their own folders beside it):

```r
source(file.path(rootFolder, "00_functions/R", "zzz.R"))
source(file.path(rootFolder, "00_functions/R", "dw_io.R"))
source(file.path(rootFolder, "00_functions/R", "dw_api.R"))
source(file.path(rootFolder, "00_functions/R", "cso_toolkit_sync.R"))
```

The consumer pins a version in `00_functions/R/.toolkit_manifest.yml`:

```yaml
source: "unicef-drp/cso-toolkit"
pulled_version: "v0.2.0"
pulled_date: "2026-05-25"
```

`cso_toolkit_check()` reads the manifest, asks GitHub for the latest
tag, and warns if the consumer is behind. `cso_toolkit_sync()` then
updates: it prints the release notes since `pulled_version`, compares
every vendored file with the new tag, writes the changed ones (asking per
file) and re-pins the manifest. `cso_toolkit_update()` does all of that
on a new branch, runs the tests and commits. See
[`templates/.toolkit_manifest.yml`](https://github.com/unicef-drp/cso-toolkit/blob/main/templates/.toolkit_manifest.yml)
for the full schema (fields, optional helpers, `local_edits` opt-out).

## What each file needs

Every file here calls small internals defined in two others: `dw_io.R`
(messages, verbosity, session state, `dw_save()` and `dw_use()`) and
`zzz.R` (the check that a package is installed). Vendor those two with
any file and source them first, `zzz.R` before `dw_io.R`. A few files
also call functions in other files, listed below; vendor those too. The
profile a scaffolder writes sources every `.R` file in `00_functions/R/`,
so a repository that vendors a file's row is covered. A script or unit
test that sources one file on its own must source the files in its row
as well.

| File | Also needs, besides `zzz.R` and `dw_io.R` |
|---|---|
| [`aggregate_data.R`](aggregate_data.R) | — |
| [`aggregate_data_v2.R`](aggregate_data_v2.R) | — |
| [`create_project.R`](create_project.R) | `cso_toolkit_sync.R` |
| [`create_sector_script.R`](create_sector_script.R) | — |
| [`cso_toolkit_sync.R`](cso_toolkit_sync.R) | — |
| [`dw_aggregate_groupings.R`](dw_aggregate_groupings.R) | `dw_groupings.R`, `dw_pop.R`, `dw_api.R`, `aggregate_data_v2.R` |
| [`dw_api.R`](dw_api.R) | — |
| [`dw_deposit.R`](dw_deposit.R) | — |
| [`dw_download.R`](dw_download.R) | `dw_run.R` |
| [`dw_groupings.R`](dw_groupings.R) | — |
| [`dw_indicator_register.R`](dw_indicator_register.R) | — |
| [`dw_io.R`](dw_io.R) | — |
| [`dw_log.R`](dw_log.R) | — |
| [`dw_map_drive.R`](dw_map_drive.R) | — |
| [`dw_mkdir.R`](dw_mkdir.R) | — |
| [`dw_nestweight.R`](dw_nestweight.R) | — |
| [`dw_places.R`](dw_places.R) | — |
| [`dw_pop.R`](dw_pop.R) | `dw_api.R` |
| [`dw_project.R`](dw_project.R) | — |
| [`dw_provenance.R`](dw_provenance.R) | — |
| [`dw_publish.R`](dw_publish.R) | — |
| [`dw_run.R`](dw_run.R) | `dw_log.R`, `dw_indicator_register.R` |
| [`dw_require_no_api.R`](dw_require_no_api.R) | — |
| [`dw_review.R`](dw_review.R) | — |
| [`generate_markdown_report.R`](generate_markdown_report.R) | — |
| [`profile_helpers.R`](profile_helpers.R) | — |
| [`test_scripts.R`](test_scripts.R) | — |
| [`zzz.R`](zzz.R) | — |

A test, `r/tests/testthat/test-vendored-file-deps.R`, reads this table.
It sources each file into a clean R session with only `zzz.R`, `dw_io.R`
and the files in its row, and makes one call with synthetic data. A file
added here without a row, or a row that misses a file, fails it.

One file is used by `dw_io.R` when it is there, `dw_review.R`: in
reviewer mode `dw_save()` checks the file it wrote against the deposit
with it, and in every mode `dw_use()` keeps the list of the files read
(`reads.yml`). Without that file both work as before, and each says once
what it left out. A new project gets the file.

## See also

- [Top-level README](https://github.com/unicef-drp/cso-toolkit/blob/main/README.md) — toolkit overview + architecture
  diagram.
- [`r/README.md`](https://github.com/unicef-drp/cso-toolkit/blob/main/r/README.md) — R package overview (install, layout,
  quick start, testing).
- [NEWS.md / Changelog](https://github.com/unicef-drp/cso-toolkit/blob/main/NEWS.md) — per-release notes.
- Sibling implementations: [`python/src/README.md`](https://github.com/unicef-drp/cso-toolkit/blob/main/python/src/README.md)
  · [`stata/src/README.md`](https://github.com/unicef-drp/cso-toolkit/blob/main/stata/src/README.md).
