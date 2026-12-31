# stata/src/ — Stata helpers

The Stata helpers cover the IO and mode contract, the collaboration
model, frozen API fetches, aggregation, vendoring, profiles, reports and
scaffolding; they mirror the R API contract from [`r/R/`](https://github.com/unicef-drp/cso-toolkit/tree/main/r/R/) so a
sector that runs partly in Stata and partly in R uses the same producer
/ reviewer contract on both sides.

## What's here

### IO helpers (since v0.2.0; later additions included)

- [`dw_save.ado`](dw_save.ado) — uniform Stata `save` wrapper. Validates
  the target directory, enforces row uniqueness on declared id vars via
  `dw_isid` (as R and Python do, #512), compresses, saves, and writes a
  sibling **`.provenance.json`** sidecar with the same shape the R
  `dw_save()` helper emits. Honours
  the producer / reviewer mode contract via `$dw_mode`; canonical writes
  in reviewer mode are BLOCKED unless `allow_canonical_write` is passed.
  An existing file is replaced only with `overwrite`, or by default for a
  reviewer's sandbox write (R's and Python's rule, v0.16.0); a filename
  ending in `.csv`, `.tsv`, `.csv.gz` or `.tsv.gz` is written as text.
  The sidecar records Stata's `datasignature` and, when `shell` can run,
  the file's `sha256` and an ISO-8601 UTC `written_at`, the keys R and
  Python compare (#334). In a multi-producer project
  it applies the out-of-band and concurrent-write guards (`takeover`
  option). Companion help: [`dw_save.sthlp`](dw_save.sthlp).
- [`dw_collaboration.ado`](dw_collaboration.ado) — the project's
  collaboration model from `cso_project.yml` (`single-producer` |
  `multi-producer`), resolved once per session. Companion help:
  [`dw_collaboration.sthlp`](dw_collaboration.sthlp).
- [`dw_set_collaboration.ado`](dw_set_collaboration.ado) — switch the
  project between single- and multi-producer: writes `cso_project.yml` and
  baselines the existing provenance sidecars, as R and Python do.
  Companion help: [`dw_set_collaboration.sthlp`](dw_set_collaboration.sthlp).
- [`dw_current_user.ado`](dw_current_user.ado) — the name recorded in the
  files the toolkit writes: `$CSO_USER_ID`, then the environment variable of
  that name, then the login. Companion help:
  [`dw_current_user.sthlp`](dw_current_user.sthlp). Internal, **vendor them
  too**: [`_dw_current_user.ado`](_dw_current_user.ado) (the same, into a
  local; the commands that record a name call it) and
  [`_dw_written_with.ado`](_dw_written_with.ado) (a record's `written_with`).
- Internal helpers for `dw_save` and `dw_collaboration` (#334), without
  help files; **vendor them with the other `.ado` files**:
  [`_dw_shell.ado`](_dw_shell.ado) (one command through `shell`),
  [`_dw_sha256.ado`](_dw_sha256.ado) (the file's SHA-256: the OS hasher,
  then Stata's Java in Stata 17+, then Mata up to 1 MB), [`_dw_utc.ado`](_dw_utc.ado) (UTC time),
  [`_dw_json.ado`](_dw_json.ado) (a JSON reader in Mata),
  [`_dw_git.ado`](_dw_git.ado) (branch, commit, settled),
  [`_dw_iso_ms.ado`](_dw_iso_ms.ado) (an ISO-8601 time in milliseconds UTC),
  [`_dw_report_header.ado`](_dw_report_header.ado) (who produced and who
  reviewed the data, for a Markdown report) and
  [`_dw_preflight.ado`](_dw_preflight.ado) (the multi-producer guards).
- [`dw_compare.ado`](dw_compare.ado) — `dw_compare(current, reference,
  idvars, valuevars, tol, report, label)`. Checks each side's id key
  with `dw_isid`, merges two `.dta` files on it and classifies each
  value column as identical, numerically-equivalent (within `tol()`),
  or different. Reports
  `added` / `removed` / `common` / `changed cells` counts plus a
  per-column breakdown. Optional Markdown summary via `report()`;
  `diagnose` profiles the mismatch (the columns, the drift of
  `numericvars()`, the key values most affected), as R's
  `dw_profile_diff()` does.
  Companion help: [`dw_compare.sthlp`](dw_compare.sthlp).
- [`dw_profile_diff.ado`](dw_profile_diff.ado) — the profile alone:
  `dw_compare, diagnose` on the same files and options.
  Companion help: [`dw_profile_diff.sthlp`](dw_profile_diff.sthlp).
- [`dw_provenance_read.ado`](dw_provenance_read.ado) and
  [`dw_provenance_diff.ado`](dw_provenance_diff.ado) — read an output's
  `.provenance.json` sidecar into `r()`, and say from two sidecars
  whether a new run reproduced the previous one (`reproduced`,
  `output_changed`, `inputs_changed`, `first_run`, `no_input_record`).
  `dw_save`'s `inputs()` records the input files and their SHA-256.
  Companion help: [`dw_provenance_read.sthlp`](dw_provenance_read.sthlp),
  [`dw_provenance_diff.sthlp`](dw_provenance_diff.sthlp).
- [`dw_mkdir.ado`](dw_mkdir.ado) — recursive `mkdir` for Stata (the
  built-in `mkdir` does not accept nested paths). Idempotent.
  Companion help: [`dw_mkdir.sthlp`](dw_mkdir.sthlp).

### Paths, keys and the session (v0.16.0)

The Stata siblings of R's and Python's functions of the same names, with
the same behaviour, checked by the parity certificate:

- [`dw_root.ado`](dw_root.ado) and [`dw_resolve_path.ado`](dw_resolve_path.ado)
  — the root of a kind of data (`$teamsWrkData`, `$teamsRawData`,
  `$dwMetaData`) and a warehouse path built under it.
- [`dw_is_canonical.ado`](dw_is_canonical.ado) — is a path in the canonical
  deposit (the test `dw_save`'s reviewer guard runs), and
  [`dw_verify_z.ado`](dw_verify_z.ado) — does a Teams file match its Z:
  copy, by size or SHA-256.
- [`dw_isid.ado`](dw_isid.ado) — stop unless keys identify every
  observation (missing keys counted as R and Python count them), and
  [`dw_merge.ado`](dw_merge.ado) — a left join that warns when a side's
  duplicates contradict `m:1` / `1:1` / `1:m` / `m:m`.
- [`dw_verbosity.ado`](dw_verbosity.ado) — the session's `$dw_verbose` and
  `$dw_debug` switches, and [`dw_toolkit_version.ado`](dw_toolkit_version.ado)
  — the release.
- [`dw_warnings.ado`](dw_warnings.ado) — the session's warnings and notes
  that carry a code, in `r()`. Companion help:
  [`dw_warnings.sthlp`](dw_warnings.sthlp). Internal, **vendor it too**:
  [`_dw_warn.ado`](_dw_warn.ado), which raises one.
- Internal: [`_dw_normpath.ado`](_dw_normpath.ado) (a path in one form,
  for comparing), [`_dw_swap_root.ado`](_dw_swap_root.ado) (the same place
  below another root), [`_dw_mode.ado`](_dw_mode.ado) (the session's mode;
  an unknown one stops), [`_dw_places.ado`](_dw_places.ado) (where a file's
  copies are on Teams and on Z:), [`_dw_mirror.ado`](_dw_mirror.ado) (copies
  a producer's file and its record there), [`_dw_same_record.ado`](_dw_same_record.ado)
  (two records compared without the mark of a copy to Z:, and two Excel files
  by their content), [`_dw_content_sha256.ado`](_dw_content_sha256.ado) (the
  checksum of a workbook without its packaging),
  [`_dw_fits_record.ado`](_dw_fits_record.ado) (is a file the one of its
  record), [`_dw_homes.ado`](_dw_homes.ado) (the block `places` of
  `cso_project.yml`), [`_dw_where.ado`](_dw_where.ado) (a file's name and
  its path in the repository, on Teams and on Z:), [`_dw_base.ado`](_dw_base.ado)
  (what this copy of the repository last read or saved),
  [`_dw_save_places.ado`](_dw_save_places.ado) (a save in the file's home and
  its copies), [`_dw_use_places.ado`](_dw_use_places.ado) (which file a read
  takes there) and [`_dw_csv_write.ado`](_dw_csv_write.ado) (`dw_save`'s
  CSV, TSV and gzip writer: LF line endings, R's and Python's bytes).
  [`_dw_review.ado`](_dw_review.ado) is `dw_save`'s check of a reviewer's
  file against the deposit, with the review file
  `<dw_records_dir>/<folder>/review.yml` (R's `dw_review.R`, Python's
  `dw_review.py`), and [`_dw_z_check.ado`](_dw_z_check.ado) looks for a
  reproduced file on Z: and adds it there when it is missing.

### Inputs in the deposit, and reviewer staging (Unreleased)

- [`dw_fetch_inputs.ado`](dw_fetch_inputs.ado) — fill a gitignored inputs
  folder from the Teams / Z: deposit (checked copies, `.gitkeep`
  placeholders) and return the input manifest; `r(inputs)` feeds
  `dw_save, inputs()`. [`dw_check_deposit.ado`](dw_check_deposit.ado) —
  does every local input have an identical copy on Teams or Z:.
  Companion help: [`dw_fetch_inputs.sthlp`](dw_fetch_inputs.sthlp),
  [`dw_check_deposit.sthlp`](dw_check_deposit.sthlp).
- [`dw_stage.ado`](dw_stage.ado) — in reviewer mode, stage a canonical
  input into the sandbox under the `.staged.json` hash guard R and Python
  write. Companion help: [`dw_stage.sthlp`](dw_stage.sthlp).
- Internal: [`_dw_files.ado`](_dw_files.ado) (list a folder recursively, a
  file's size and modification time, a nested `mkdir`),
  [`_dw_deposit_dirs.ado`](_dw_deposit_dirs.ado) (the Teams and Z:
  deposit folders) and [`_dw_deposit_compare.ado`](_dw_deposit_compare.ado)
  (one side's status).

### Original source files, as published (Unreleased)

- [`dw_download_raw.ado`](dw_download_raw.ado) — download a file that a
  source publishes at a web address into the raw data folder: checked
  before it is saved (size and checksum when the server gives them; a gzip
  file must read to its end, a zip or Excel file must list its contents),
  never replaced by a different file unless asked, with a provenance
  record that keeps every download. A producer's file is also copied to
  Z:; a reviewer's goes to the sandbox, never to the deposit.
  [`dw_download_files.ado`](dw_download_files.ado) — the same for a list
  of files, with a manifest (`download.json`) beside the folders of the
  runs. Both need Stata 17 or later (Java). Companion help:
  [`dw_download_raw.sthlp`](dw_download_raw.sthlp),
  [`dw_download_files.sthlp`](dw_download_files.sthlp).
- [`dw_unzip.ado`](dw_unzip.ado) — extract a zip of the raw data folder into
  a folder beside it, with a record of each file and a list of all
  (`unzip_manifest.json`). Stata 17 or later (Java). Companion help:
  [`dw_unzip.sthlp`](dw_unzip.sthlp).
- [`dw_sync_places.ado`](dw_sync_places.ado) — in a project that sets `places`,
  brings the repository, Teams and Z: in step for a file or a folder.
  [`dw_commit_manifests.ado`](dw_commit_manifests.ado) — commits the records of
  the data files, and nothing else. Internal:
  [`_dw_manifest.ado`](_dw_manifest.ado). Companion help:
  [`dw_sync_places.sthlp`](dw_sync_places.sthlp),
  [`dw_commit_manifests.sthlp`](dw_commit_manifests.sthlp).
- [`dw_replace_z.ado`](dw_replace_z.ado) — for a reviewer: replaces one old
  copy on Z: with the deposit's file and record, and keeps the old copy. Needs
  Stata 17 or later (Java). Companion help:
  [`dw_replace_z.sthlp`](dw_replace_z.sthlp).
- Internal: [`_dw_download.ado`](_dw_download.ado) (one download, returned
  without stopping, so that a list goes on with its other files).

### API fetches, the URL freeze and publishing (Unreleased)

- [`dw_api_fetch.ado`](dw_api_fetch.ado) — the frozen copy first (sandbox, then
  canonical; any source's frozen table), the reviewer refusal, and a live
  fetch of the `csv` and `github_raw` sources with Stata's `copy`, written
  with `dw_save`. The other sources are fetched with R or Python, or by a
  command of your own (`fetch()`). Internal, **vendor it too**:
  [`_dw_fetch_age.ado`](_dw_fetch_age.ado), how old a frozen fetch is, which
  `dw_api_inventory` and `dw_publish` call as well, and
  [`_dw_run_list.ado`](_dw_run_list.ado), the lists of the files a run reads and
  fetches, which `dw_use`, `dw_merge`, `dw_download_raw`, `dw_groupings` and
  `dw_run` call as well. `dw_use` also needs
  [`_dw_read_keep.ado`](_dw_read_keep.ado), what a read leaves behind (a record,
  `reads.yml`, the report), and [`_dw_resolve_read.ado`](_dw_resolve_read.ado),
  where a file is read from in each mode.
  Companion help: [`dw_api_fetch.sthlp`](dw_api_fetch.sthlp).
- [`dw_default_unicef_allowlist.ado`](dw_default_unicef_allowlist.ado) —
  the two unicef-drp GitHub patterns; `set` puts them in
  `$dw_url_allowlist`, which `dw_use` checks before it reads a URL
  (the URL freeze, [`_dw_url_freeze.ado`](_dw_url_freeze.ado), with the
  matcher [`_dw_url_allowed.ado`](_dw_url_allowed.ado)). Companion help:
  [`dw_default_unicef_allowlist.sthlp`](dw_default_unicef_allowlist.sthlp).
- [`dw_publish.ado`](dw_publish.ado) — the Helix dry run: the checks R and
  Python make and the payload in `r()`; `live` stops until live submission
  lands (#15). Internal, **vendor it too**:
  [`_dw_publish_check.ado`](_dw_publish_check.ado), the check of the deposit
  and Z:, the publication record and the publisher's report. Companion help:
  [`dw_publish.sthlp`](dw_publish.sthlp).
- [`dw_api_inventory.ado`](dw_api_inventory.ado) — one row per frozen copy
  (api, fetch key, extension, size, time, `fetched_at` from the sidecar, age
  in days, path).
  Companion help: [`dw_api_inventory.sthlp`](dw_api_inventory.sthlp).
- [`dw_use_fetch.ado`](dw_use_fetch.ado) — reads a saved fetch and never calls
  the API; it runs `dw_api_fetch`. Companion help:
  [`dw_use_fetch.sthlp`](dw_use_fetch.sthlp).
  [`dw_api_cached.ado`](dw_api_cached.ado) was removed in v0.21.0: it stops
  and names `dw_api_fetch` ([`dw_api_cached.sthlp`](dw_api_cached.sthlp)).
- [`dw_pop.ado`](dw_pop.ado) — the population of each country, by age and
  sex, as an estimate or a projection: the UN's by default, or the World
  Bank's from the copy a producer froze with R or Python.
  Companion help: [`dw_pop.sthlp`](dw_pop.sthlp). Internal:
  [`_dw_pop_get.ado`](_dw_pop_get.ado) (the table, without the note; shared
  with `dw_aggregate_groupings`) and [`_dw_pop_wpp.ado`](_dw_pop_wpp.ado) (the
  UN Population Division's own file of scenarios).
- Internal: [`_dw_api_cache_path.ado`](_dw_api_cache_path.ado) (the frozen
  copy's path), [`_dw_api_versions.ado`](_dw_api_versions.ado) (the copies in
  a source's folder, current and earlier) and [`_dw_args.ado`](_dw_args.ado) (an option's old name
  stops; so does `overwrite` in a reviewer session).

### Vendoring and updates (Unreleased)

The Stata siblings of R's and Python's sync helpers. They manage the same
vendored R and Python helpers and the same `.toolkit_manifest.yml` (in
`$dwFunct`, else `00_functions/`, else its `stata/` folder; to update R's
copy, `$dwFunct` is `00_functions/R`), read releases from a local clone of
the toolkit through git (`toolkitsource()`, else `CSO_TOOLKIT_ROOT`), and
are never interactive: a write by `cso_toolkit_pull` or
`cso_toolkit_sync` needs `noconfirm` (`cso_toolkit_update` takes none). Reviewer mode forbids
the writes and the network call.

- [`cso_toolkit_check.ado`](cso_toolkit_check.ado) — the pin against a
  target or the latest tag, the warning, and the box with `noquiet`.
- [`cso_toolkit_diff.ado`](cso_toolkit_diff.ado) — each vendored file's
  status against a release, in `r()`.
- [`cso_toolkit_pull.ado`](cso_toolkit_pull.ado) — the files rewritten
  from the release (LF bytes, written atomically) and the manifest
  re-pinned line by line; `dryrun`, `allowdowngrade`.
- [`cso_toolkit_sync.ado`](cso_toolkit_sync.ado) — the release notes since
  the pin, then the pull to the target.
- [`cso_toolkit_update.ado`](cso_toolkit_update.ado) — the whole update on
  a new branch, up to the commit, with the tests (`testcommand()`,
  `notest`) and the push and pull-request commands in `r()`.
- Internal: [`_cso_vendor.ado`](_cso_vendor.ado) (the engine, in Mata) and
  [`_cso_version_behind.ado`](_cso_version_behind.ado) (the version
  comparison). Companion help: one `.sthlp` per command.

### Profiles, the data report and the contract auditor (Unreleased)

The Stata siblings of R's and Python's profile, report and auditor
helpers, checked by the parity cases `review_profile_checks`,
`markdown_report`, `markdown_report_noise` and `script_rules`.

- [`dw_profile_create.ado`](dw_profile_create.ado) — write
  `profile_<repo>.do`: the user from the environment, `set seed`,
  `dw_load_config` (the user block and `dw_mode`), the reviewer no-API
  notice, `dw_collaboration`, a check that the helpers are installed and
  the `global profile_<repo> 1` sentinel; `zdrivecheck`, `nodwmode`,
  `title()`, `author()`, `replace`.
- [`dw_profile_review.ado`](dw_profile_review.ado) — the ten checks of R
  and Python on a profile do-file, each `pass`, `warn` or `fail`, in
  `r()`; `norequiredwmode`, `requirezdrive`.
- [`dw_generate_markdown_report.ado`](dw_generate_markdown_report.ado) —
  the descriptive-statistics Markdown report for one CSV file, byte for
  byte the layout of R and Python; `country()`, `year()`, `indicator()`
  and `value()` name the columns. The data in memory are kept.
- [`dw_process_all_csv_files.ado`](dw_process_all_csv_files.ado) — the
  same report for every CSV file in a folder.
- [`dw_test_scripts.ado`](dw_test_scripts.ado) — the contract auditor
  for `.do` and `.ado` files: direct `use`, `save`, `import`/`export
  delimited`, Excel, `yaml read`/`write`, `copy` from a URL, `sdmxuse`,
  `wbopendata` and shell downloads, with the rule ids and families of R
  and Python. Comments and string contents are skipped; a
  `// cso-allow: <rule-id>` comment allows a line. Results in `r()`, or
  as data with `clear`; `customrules()`, `erroronviolation`.
  Companion help: one `.sthlp` per command.

### Starting a repository and sector scripts (Unreleased)

The Stata siblings of R's and Python's scaffolding functions, with the
same files, statuses and refusals. The repository templates are the
toolkit's `templates/` folder, read from a clone (the one whose
`stata/src` is on the adopath, else `toolkitsource()` or
`CSO_TOOLKIT_ROOT`): `net install` cannot carry a folder tree.

- [`create_research_project.ado`](create_research_project.ado) and
  [`create_official_stats_project.ado`](create_official_stats_project.ado)
  — a new repository's floor (`cso_project.yml`, `tools/check.R`, the
  hook, the agent files, the skeletons); `collaboration()` is required;
  `vendor`/`vendorfiles()` copy helpers from a release tag of the clone
  into `00_functions/R/` (`vendorlayout(flat)`: `00_functions/`),
  `workflows` adds the opt-in workflows, `git` runs `git init` with
  `develop` and the hook path. Results in `r()`, one file per row.
- [`dw_create_sector_script.ado`](dw_create_sector_script.ado) — a
  sector run script, `<basedir>/<code>/00_run_<code>.do`: the profile
  check, logging, the run time and a `capture noisily` block that sets
  `$errorOccurred`, as R's `tryCatch` and Python's `try` do.
- [`create_dw_sector_script.ado`](create_dw_sector_script.ado) — the same
  in DW-Production's `01_dw_prep/012_codes/`, with its profile and
  folders.
- Internal: [`_cso_project.ado`](_cso_project.ado) (the engine, in Mata,
  on the vendoring engine's helpers). Companion help: one `.sthlp` per
  command. R's older `create_sector_script()` name has no Stata copy:
  Stata never had it.

### Running the pipeline from the run plan (Unreleased)

The Stata siblings of R's `dw_run()`, `dw_run_indicators()` and
`dw_run_scope()`: the same run plan (`run_plan.yml`), selection, order of
steps, verdicts, log lines, run folder and `run.json`. A step is a
do-file. Each help file's "Differences from R" says what Stata does not
do: it does not read the indicator register, has no `quit_on_failure`,
no `dw_log_output` or `dw_log_compare`, and refuses a `dw_run` inside a
step.

- [`dw_run.ado`](dw_run.ado) — run every sector, one sector, one domain or
  some indicators (`sector()`, `domain()`, `indicator()`), list the steps
  without running them (`action(plan)`), or read the deposited outputs
  (`action(load)`). It compares the outputs the plan lists with
  `dw_compare` and returns the verdict (`clean`, `differs`, `unverified`,
  `errors`) and every step and node in `r()`. With `$dw_records_dir` set,
  each run keeps a folder with its log, its reports, the records of the
  data folders it writes to and `run.json`, copied add-only to the shared
  stores. The plan's YAML is read by the command's own Mata reader (no
  other package). Companion help: [`dw_run.sthlp`](dw_run.sthlp).
- [`dw_run_indicators.ado`](dw_run_indicators.ado) — inside a step, the
  codes the run asks for, in `r(indicators)`; empty for every code.
  Companion help: [`dw_run_indicators.sthlp`](dw_run_indicators.sthlp).
- [`dw_run_scope.ado`](dw_run_scope.ado) — inside a step, the run's
  sector, domains and codes; outside a run, `DW_SCOPE_DOMAINS` and
  `DW_SCOPE_INDICATORS`. Companion help:
  [`dw_run_scope.sthlp`](dw_run_scope.sthlp).

### Aggregation and groupings (v0.16.0)

The Stata siblings of R's and Python's aggregation helpers, checked by the
parity certificate. Like `collapse`, the aggregators replace the data in
memory, and every command leaves the data as they were on error:

- [`dw_aggregate_data_v2.ado`](dw_aggregate_data_v2.ado) — one row per
  group with the aggregate and its coverage columns, and a world row;
  [`dw_aggregate_data.ado`](dw_aggregate_data.ado) — the first version,
  kept for older code.
- [`dw_apply_time_window.ado`](dw_apply_time_window.ado) — each country's
  latest row within a window of years, with exemptions and exclusions, and
  [`dw_generate_agg_footnote.ado`](dw_generate_agg_footnote.ado) — the
  coverage footnote in `r(footnote)`, rounded half to even as R and Python
  round.
- [`dw_nestweight.ado`](dw_nestweight.ado) — moves each stratum's weight
  onto its observed rows.
- [`dw_groupings.ado`](dw_groupings.ado) — the map of groups and member
  countries from the frozen release file, its SHA-256 checked; it never
  fetches. [`dw_aggregate_groupings.ado`](dw_aggregate_groupings.ado) —
  group rows appended to a country table, weighted by the UN's population
  (`weight(population)`, the default), the World Bank's (`popsource(wb)`)
  or by a variable.

### Mode-contract helpers (since v0.4.0)

- [`dw_use.ado`](dw_use.ado) — uniform Stata read wrapper. Auto-dispatches
  on `.dta` / `.csv` / `.tsv` (gzipped too) / `.xlsx`. Applies the v0.4.0 mode-branched read
  order — producer mode is local-first with canonical fallback (v0.3.0
  preserved), reviewer mode is network-first (Teams → Z: → repo-local
  with provenance warning → hard-stop). Parses the sibling
  `.provenance.json` sidecar's `datasignature` and compares it against
  the live read; runs a non-blocking Z:-drive integrity check (size by
  default, `datasignature` deep check on request). Companion help:
  [`dw_use.sthlp`](dw_use.sthlp).
- [`dw_require_no_api.ado`](dw_require_no_api.ado) — preflight gate that
  aborts (Stata error 459) unless `$dw_mode` is `producer` and
  `$dw_apis_allowed` is `true`. Use at the
  top of any script that would otherwise call a live external API; the
  optional `context()` argument labels the failing call site in the
  error log. Companion help:
  [`dw_require_no_api.sthlp`](dw_require_no_api.sthlp).
- [`dw_load_config.ado`](dw_load_config.ado) — hand-rolled YAML reader
  for `~/.config/user_config.yml` (path overridable via `filepath()`).
  Populates `$dw_mode` + the `teams*`, `dwZDrive`/`dwZDriveUNC`, and
  `sandboxRoot` path globals. No external dependency (AppLocker-safe).
  Hard-stops when `dw_mode` is missing or not in `{producer, reviewer}`.
  Reads the user's block (named after the user), then top-level keys
  as a fallback; `dw_mode` comes from `dw_mode_by_project[<project>]`,
  else `dw_mode`; another tool's block (e.g. `datalib:`) is ignored.
  `dw_user_id` in the user's block sets `$CSO_USER_ID`, unless it or the
  environment variable is already set. Companion help:
  [`dw_load_config.sthlp`](dw_load_config.sthlp).

### Onboarding helpers (since v0.6.0)

- [`dw_map_drive.ado`](dw_map_drive.ado) — map the team network drive
  (default `Z:`) from `dwZDrive`/`dwZDriveUNC` via `dw_load_config`, using
  `net use`. Windows-only; safe by default (never disturbs an existing
  mapping unless `force`; `dryrun` previews; `discover` reads a mapped
  drive's UNC). The toolkit port of datalib's `mapzdrive`. Companion help:
  [`dw_map_drive.sthlp`](dw_map_drive.sthlp).

## Lineage

These helpers descend from the World Bank
[EduAnalyticsToolkit](https://github.com/worldbank/EduAnalyticsToolkit)
family:

| cso-toolkit | EduAnalyticsToolkit ancestor |
|---|---|
| `dw_save.ado` | `edukit_save.ado` / `savemetadata.ado` (Diana Goldemberg) |
| `dw_compare.ado` | `comparefiles.ado` / `edukit_comparefiles.ado` (Kristoffer Bjärkefur) |
| `dw_mkdir.ado` | `rmkdir.ado` / `edukit_rmkdir.ado` (Kristoffer Bjärkefur) |
| `dw_use.ado` | new (cso-toolkit v0.4.0; mirrors `r/R/dw_io.R::dw_use`) |
| `dw_require_no_api.ado` | new (cso-toolkit v0.4.0; mirrors `r/R/dw_require_no_api.R`) |
| `dw_load_config.ado` | new (cso-toolkit v0.4.0; hand-rolled YAML subset) |
| `dw_map_drive.ado` | port of datalib `mapzdrive` (cso-toolkit v0.6.0) |

Each port keeps the upstream's algorithmic core and credits the original
author in its header. The cso-toolkit versions deliberately diverge on
three axes:

1. **Naming and namespace**. Renamed `dw_*` to align with the R helper
   family and avoid clashing with installations of the upstream EduAnalyticsToolkit.
2. **Metadata model**. Upstream `edukit_save` stores metadata as Stata
   `char _dta[...]` entries inside the `.dta` file; `dw_save` writes a
   sibling `.provenance.json` sidecar that the R-side `dw_io`
   integrity checks can also read. This keeps producer / reviewer
   round-trips coherent across R and Stata.
3. **Scope**. `dw_compare` is sized for the cso-toolkit IO contract
   (publication-gate sized — row counts, per-column diff count) rather
   than full editorial diffs. For rich Markdown row-diff reports,
   continue to use the upstream `comparefiles` command directly.

## Installation

Vendoring is the production model; `net install` (see
[stata/README.md](../README.md), Option C) also works. From your project's Stata working directory,
either prepend the cso-toolkit clone to your `adopath`:

```stata
adopath ++ "C:/Github/myados/cso-toolkit/stata/src"
which dw_save
```

…or copy the `.ado` and `.sthlp` files into your project's `ado/`
folder and let Stata pick them up via the personal adopath.

## Mode contract — wiring the producer / reviewer switch in Stata

In your project profile (a `.do` file sourced at session start), call
`dw_load_config` to read `~/.config/user_config.yml` and populate the
session globals:

```stata
* --- session start: profile.do ---
adopath ++ "C:/Github/myados/cso-toolkit/stata/src"
dw_load_config
* sets $dw_mode + the team* globals; hard-stops if `dw_mode` is missing
* or set to anything other than producer | reviewer | publisher.

* any script that would otherwise call a live API runs this first:
dw_require_no_api , context("ed/06_pull_uis")
```

When `$dw_mode == "reviewer"`, any `dw_save` call whose `path()` starts
with one of the canonical roots will abort with Stata error 459 unless
the caller passes `allow_canonical_write` (DBM bootstraps only). The
same is true for any `path()` under `$dwZDrive` as of v0.4.0.

## History: v0.4.0 (issue #5)

Closed by [issue #5](https://github.com/unicef-drp/cso-toolkit/issues/5):

- `dw_use.ado` ships — the Stata side now has the full read contract
  including reviewer-mode network-first resolution and the Z: drive
  integrity check.
- `dw_require_no_api.ado` ships — the reviewer-mode no-API guard now
  exists on the Stata side, matching the R + Python helpers.
- `dw_load_config.ado` ships — the YAML-config loader is now bundled,
  AppLocker-safe (no external dependency), and the documented schema is
  validated on read.

Stata-side Parquet / RDS support is intentionally out of scope: producer
pipelines needing those formats route through R or Python and
`dw_save()` the result to `.dta` for Stata consumption.

## See also

- [Top-level README](https://github.com/unicef-drp/cso-toolkit/blob/main/README.md) — toolkit overview + architecture
  diagram.
- [`stata/README.md`](https://github.com/unicef-drp/cso-toolkit/blob/main/stata/README.md) — Stata package overview (install,
  layout, mode contract, known limitations).
- [NEWS.md / Changelog](https://github.com/unicef-drp/cso-toolkit/blob/main/NEWS.md) — per-release notes.
- Sibling implementations: [`r/R/README.md`](https://github.com/unicef-drp/cso-toolkit/blob/main/r/R/README.md)
  · [`python/src/README.md`](https://github.com/unicef-drp/cso-toolkit/blob/main/python/src/README.md).
