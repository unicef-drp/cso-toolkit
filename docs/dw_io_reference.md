# `dw_io.R` — uniform file IO reference

Detailed per-function reference for the IO helpers shipped in
[`r/R/dw_io.R`](../r/R/dw_io.R). Companion overview lives in the top-level
[README](../README.md); the producer / reviewer mode contract these helpers
enforce is documented in
[`mode_contract_integration.md`](mode_contract_integration.md).

## `dw_save(x, ...)`

Save an object to disk. Auto-dispatches on the file extension. Two call
styles:

```r
# Path-style — used when you already have the absolute path
dw_save(df, path = file.path(teamsWrkData, "ed/dw_ed_edu.csv"))

# Structured — auto-resolves via session-mode path globals
dw_save(df, name = "dw_ed_edu.csv", sector = "ed", kind = "wrk")
```

**Supported extensions** (CSV / TSV / TXT, XLSX single + multi-sheet, RDS,
RData, DTA, Parquet, JSON, YAML); auto-compresses CSVs when `compress = TRUE`
(writes `.csv.gz`).

**Quality contract.** Pass `isid = c(...)` for Stata-style uniqueness
assertion before writing. If any duplicate rows exist on the declared keys,
the call stops with the count and the first 5 dupes printed:

```r
dw_save(df, name = "dw_ed_edu.csv", sector = "ed", kind = "wrk",
        isid = c("DATAFLOW","REF_AREA","INDICATOR","SEX",
                 "WEALTH_QUINTILE","RESIDENCE","TIME_PERIOD"))
```

**Mode contract (v0.4.0 tightening).**

- **Reviewer mode.** Writes that resolve under canonical paths
  (`teamsWrkDataCanonical`, `teamsRawDataCanonical`) OR under the
  configured `dwZDrive` root **stop** with the provenance-contract
  envelope. The Z: branch is new in v0.4.0; v0.3.0 only refused canonical
  writes. Pass `allow_canonical_write = TRUE` for deliberate Database
  Manager bootstraps (e.g., depositing a one-time cache into 060 from a
  reviewer-mode session).
- **Producer mode.** Every primary write fans out redundantly to BOTH the
  Teams canonical equivalent AND the Z: drive equivalent (whichever are
  available). The helper **hard-stops** if neither mirror is configured —
  producer outputs cannot live only on the producer's laptop.
- **Overwrite gate.** `overwrite` defaults to `NULL`: TRUE for a
  reviewer's sandbox write, FALSE for a producer write, a session
  without `dw_mode`, or a canonical or Z: target. (It defaulted to TRUE
  up to v0.3.0.) The check examines every destination that will be
  written (primary, Teams mirror, Z: mirror); the helper refuses if any
  of them already exists. In producer mode, replacing an existing
  deposit with `overwrite = TRUE` also asks for confirmation: a `[y/N]`
  prompt, or `force = TRUE` when the session is not interactive (the same in Python and Stata).

**Mirror behaviour.** v0.4.0 replaces the v0.3.0 `mirror_to_z` argument
with automatic, paired mirroring. Each successful primary write:

1. Writes the primary file (atomic rename from `.tmp`).
2. Emits the `.provenance.json` sidecar next to the primary.
3. Copies primary + sidecar to the Teams canonical equivalent (skipped
   when primary already lies under canonical).
4. Copies primary + sidecar to the Z: drive equivalent (skipped when
   `dw_z_available = FALSE`).

Steps 3 and 4 are non-blocking — they emit envelope-shaped warnings on
failure rather than rolling back the primary write.

**Provenance sidecar.** Every write emits `<path>.provenance.json` with
`written_at`, `user`, `dw_mode`, `written_with` (language, its version, the
toolkit's version), `sha256`, schema (rows/cols/columns), and
any user-supplied `metadata = list(...)`:

```r
dw_save(df, name = "dw_ed_edu.csv", sector = "ed", kind = "wrk",
        metadata = list(
          title    = "Education indicators — UNICEF DW format",
          producer = "01_dw_prep/012_codes/ed/02_aggregate_uis_sdg.R",
          sources  = c("UIS bulk SDG_092025", "WPP 2024"),
          contact  = "@karavan88",
          vintage  = "2026-05"
        ))
```

**Multi-producer projects (`takeover`, since v0.10.0).** When the repository's
`cso_project.yml` sets `collaboration: multi-producer` (see
`dw_collaboration()` below), a non-reviewer write over an existing output
that has a sidecar stops with a `[cso_toolkit.dw_save]` envelope when:

- the file's SHA-256 no longer matches its sidecar (**out-of-band change**:
  someone edited it without `dw_save()`), or
- the sidecar says another user wrote it after this session started
  (**concurrent write**), unless that version is committed and
  unchanged: it came with a `git pull`.

Pass `takeover = TRUE` (Python: `takeover=True`) after checking what
happened; the override is recorded in the new sidecar as `takeover`
(`user`, `at`, `overrode`). A write that only follows another producer's
prints a note and proceeds. Multi-producer sidecars also carry
`collaboration`, `previous_sha256`, `previous_user`, `previous_written_at`,
`git_branch` and `git_commit`. Reviewer sandbox writes skip the guards.
Single-producer projects are unaffected. Stata: `dw_collaboration` and
`dw_save, ... takeover` (#168), without Python since #334: the OS hasher,
clock and git through `shell`; where `shell` cannot run a multi-producer
Stata write stops unless `takeover`.

```r
dw_save(df, path = out_csv, overwrite = TRUE, force = TRUE, takeover = TRUE)
```

## `dw_collaboration(root = NULL, reload = FALSE)` and `dw_set_collaboration(model, root = NULL, members = NULL, baseline = TRUE)` (since v0.10.0; R, Python and Stata)

The number of producers is a **project** property, committed in
`cso_project.yml` at the repository root; session modes (`dw_mode`) stay per
person. No file means `single-producer`.

```r
dw_collaboration()          # "single-producer" | "multi-producer"
                            # resolved once per session (discovery walks up from
                            # rootFolder / the working directory to the
                            # repository root); cached as dw_collaboration_model,
                            # with dw_project_file and dw_session_start

dw_set_collaboration("multi-producer", root = rootFolder,
                     members = c("jdoe", "kbarnes"))
# writes cso_project.yml and adds a `baseline` object to every existing
# *.provenance.json under root without changing sha256 or any other field;
# returns (invisibly) project_file, collaboration, project_file_changed,
# sidecars_found, sidecars_updated, updated
```

`dw_set_collaboration()` is idempotent and refuses in reviewer mode. Commit
its result as one reviewed pull request. `dw_collaboration()` stops with a
`[cso_toolkit.dw_collaboration]` envelope when the file is not valid YAML,
declares another `schema`, or sets an unknown model. A template is in
`templates/cso_project.yml`. `dw_collaboration()` and the `dw_save()` guards
live in `dw_io.R`; `dw_set_collaboration()` lives in `dw_project.R` (vendor
it to switch a project). Python: `cso_toolkit.dw_collaboration`,
`cso_toolkit.dw_set_collaboration`. Stata: `dw_collaboration, root() reload`
and `dw_set_collaboration model, root() members() nobaseline`.

## `dw_use(...)`

Read a file. Same path resolution as `dw_save`. Auto-dispatches on extension.
Returns a tibble by default; pass `as = "data.frame"` or `as = "data.table"`
to change.

```r
edu <- dw_use(name = "dw_ed_edu.csv", sector = "ed", kind = "wrk")
edu <- dw_use(path = "C:/path/to/file.parquet", cols = c("REF_AREA","OBS_VALUE"))
```

### Column subset — strict (default) and lenient (`v0.4.3+`)

`dw_use()` accepts an optional `cols = c("a", "b", "c")` to restrict the read.
Default behaviour is **strict**: each requested column must exist in the
file's schema, otherwise the underlying reader errors. This matches the
contract of `data.table::fread(select = ...)`,
`arrow::read_parquet(col_select = ...)`, and
`haven::read_dta(col_select = ...)`.

`v0.4.3+` adds a `cols_lenient = FALSE` flag that flips the contract to
the `dplyr::any_of()` "select if present" intent — but does it inside
`dw_use()`, so the caller does NOT have to invoke tidyselect helpers at
the top level (which errors fatally under tidyselect ≥ 1.2.0):

```r
# Strict (default): errors if "MAYBE_PRESENT_COL" is missing from the schema
df <- dw_use(path = parquet_path, cols = c("REF_AREA", "OBS_VALUE", "MAYBE_PRESENT_COL"))

# Lenient: intersect with the file's actual schema; missing cols are
# silently dropped, empty intersection -> warning + read all columns
df <- dw_use(path = parquet_path,
             cols = c("REF_AREA", "OBS_VALUE", "MAYBE_PRESENT_COL"),
             cols_lenient = TRUE)
```

When `cols_lenient = TRUE`, `dw_use` introspects the file schema cheaply
(metadata-only) before the read:

- **parquet** → `arrow::open_dataset(path)$schema$names`
- **csv / tsv / txt** → `data.table::fread(path, nrows = 0)` header read
- **dta** → `haven::read_dta(path, n_max = 0)` header read
- **xlsx / xlsm** → `readxl::read_xlsx(path, n_max = 0)` header read

If schema introspection fails (corrupt header etc.) it emits a warning and
passes `cols` through unchanged.

**`col_select = NULL` discipline (`v0.4.3+` fix).** Pre-`v0.4.3`,
`dw_use(parquet_path)` with no `cols` argument unconditionally passed
`col_select = NULL` to `arrow::read_parquet()`. Arrow interpreted that as
"select zero columns" rather than "select all", returning a zero-column
tibble; the dta branch via haven exhibited the analogous behaviour.
`v0.4.3` patches both branches with conditional dispatch — `col_select`
is only passed when `cols` is non-NULL. The user-facing effect:
`dw_use(path)` (without cols) now reliably returns all columns regardless
of the file format.

**Migration for sector scripts** (from the DW-Production NT audit
2026-05-27):

```r
# Before (any_of at top level errors under tidyselect >= 1.2.0):
df <- dw_use(parquet_path, cols = dplyr::any_of(c("a", "b", "c")))

# After:
df <- dw_use(parquet_path, cols = c("a", "b", "c"), cols_lenient = TRUE)

# Before (all_of at top level is deprecated and warns):
df <- dw_use(parquet_path, cols = dplyr::all_of(c("a", "b", "c")))

# After (bare character vector keeps strict semantics):
df <- dw_use(parquet_path, cols = c("a", "b", "c"))
```

**Z: integrity check.** When reading a canonical file with
`dw_z_available = TRUE` (in any mode), the helper compares Teams ↔ Z: by file size by default. Mismatch emits a
warning; the read still completes. Use `verify_z = "sha256"` for a deep
check; `verify_z = FALSE` to skip.

**Resolution order (v0.4.0).** Reviewer and producer sessions resolve
differently to enforce provenance:

- **Producer / unknown mode** (v0.3.0 preserved). Local-first: try the
  literal path; if missing and `fallback_canonical = TRUE`, walk the
  `teams*Data -> teams*DataCanonical` prefix map and use canonical when
  available.
- **Reviewer mode** (network-first; new in v0.4.0). Tries the Teams
  canonical equivalent first, then the Z: drive mirror, then falls back
  to the repo-local copy with an envelope-shaped `warning()` flagging the
  provenance gap. If the file is missing in all three locations, the
  helper raises an envelope-shaped error pointing the reviewer to the
  sector producer. Disable the local fallback with
  `fallback_canonical = FALSE`.

## `dw_toolkit_version()`

Return the toolkit semver as a single string. Use it to stamp logs or
to assert minimum-version requirements in consumer profiles:

```r
stopifnot(utils::compareVersion(dw_toolkit_version(), "0.4.0") >= 0)
```

## `dw_current_user()` (since v0.21.0)

Return the name the toolkit records in the files it writes:
`CSO_USER_ID`, which the profile sets from `dw_user_id` in your block of
`user_config.yml`, or your login when none is set. Use it in a script that
writes its own records.

## `dw_root(kind = c("wrk", "raw", "meta"))` (since v0.4.6)

Public wrapper around the internal `.dw_root_for()`. Returns the
absolute path to the mode-aware repo / canonical root for one of the
three vendored data kinds. Sector scripts use it to build paths
without needing to know whether the session is producer or reviewer
mode:

```r
# resolves to the repo-local wrkdata root in reviewer mode,
# or the canonical Teams wrkdata root in producer mode
final_path <- file.path(dw_root("wrk"), "nt", "2025", "dw_nut.csv")
```

The wrapper was added in v0.4.6 (issue
[#53](https://github.com/unicef-drp/cso-toolkit/issues/53)) so that
DW-Production sector scripts carried forward from the v0.3.x era —
which already called `dw_root()` directly — resolve without a
`could not find function "dw_root"` error after vendoring v0.4.x.

## `dw_compare(current, reference, by, value_cols, ...)`

Generalised compare-vs-canonical. Normalises missingness, joins on `by`,
classifies each value column as identical / numerically-equivalent (within
`tol`) / differs. Returns a list: `summary`, `added`, `removed`, `changed`.
Optionally writes per-segment CSV reports.

```r
report <- dw_compare(
  current   = dw_use(name = "dw_ed_edu.csv", sector = "ed", kind = "wrk"),
  reference = dw_use(path = file.path(teamsWrkDataCanonical, "ed/dw_ed_edu.csv")),
  by         = c("DATAFLOW","REF_AREA","INDICATOR","SEX",
                 "WEALTH_QUINTILE","TIME_PERIOD"),
  value_cols = c("OBS_VALUE", "DATA_SOURCE"),
  numeric_value_cols = "OBS_VALUE",
  tol        = 1e-5,
  label      = "ed_dw_edu",
  write_report_to = file.path(tempdir(), "ed_compare")
)
report$summary   # row counts and diff classification
```

`diagnose = TRUE` adds `report$profile` (also `dw_profile_diff(report, by,
numeric_value_cols)`): `columns` (which value columns differ), `magnitude`
(absolute and relative q50 / q90 / q99 / max of each numeric column's drift,
over the rows where it changed), `keys` (the top values of each key among the
changed rows, with their share), `added` / `removed` (the same for those
rows) and `text` (the printed lines; `<label>_profile.txt` with
`write_report_to`). Python: the same, as a dict of DataFrames. Stata:
`dw_compare, diagnose` (or `dw_profile_diff`) prints the profile, adds it to
`report()`, and returns it in `r(diag_*)`.

`report = TRUE` with `write_report_to` writes the detailed report,
`<label>_compare.md`. Its header names who produced the reference (from the
record beside the file) and, in a reviewer's session, who reviewed it.
`refresh = FALSE` keeps a report that is there. Stata: `report()`,
`refsource()` and `norefresh`.

When `current` and `reference` are both paths that resolve to the same file
(in reviewer mode a sandbox path is read network-first from the canonical
deposit), `dw_compare` stops with a `[cso_toolkit.dw_compare]` envelope
instead of reporting a false "0 changed" (#111). Pass the new data as a data
frame.

## `dw_merge(x, using, by, how)`

Stata-style merge with cardinality assertion. `how ∈ {"m:1","1:1","1:m","m:m"}`.
Warns if `x` or `y` duplication doesn't match the declared cardinality.
The `using` side can be a path string (auto-read via `dw_use`) or a data
frame already in memory.

```r
enriched <- dw_merge(
  edu_sdg_uis,
  using = file.path(teamsRawData, "ed/metadata/regions.csv"),
  by    = "ISO3",
  how   = "m:1"
)
```

## `dw_isid(df, keys)` and `dw_verify_z(path)`

Lower-level helpers exposed for standalone use. `dw_isid` is the uniqueness
check invoked automatically by `dw_save(..., isid = ...)`. `dw_verify_z` is
the integrity check invoked automatically by `dw_use` on canonical reads.

## `dw_fetch_inputs(local_root, rel_dir, pattern, copy, gitkeep)` and `dw_check_deposit(paths, local_root, rel_dir)`

For pipelines whose raw inputs are kept out of Git in a local folder that
mirrors a deposit folder: `<repo>/<rel_dir>` locally corresponds to
`<teamsFolderCanonical>/<rel_dir>` on Teams and `<dwZDrive>/<rel_dir>` on Z:.

```r
rel <- "02_consultations/023_targets/inputs"
manifest <- dw_fetch_inputs(
  local_root = file.path(projectFolder, rel),
  rel_dir    = rel,
  pattern    = "_20(23|24|25)\\.(csv|txt)$"
)
data <- lapply(manifest$path, readr::read_csv)
dw_save(result, path = out_csv,
        metadata = list(inputs = manifest[, c("file", "sha256", "origin")]))
```

`dw_fetch_inputs` lists inputs locally and on Teams / Z:, stops if Teams and
Z: disagree, copies deposit-only files into `local_root` (Z: preferred,
SHA-256-verified, atomic rename) or reads them in place with `copy = FALSE`,
creates a `.gitkeep` in `local_root` and every local or deposit subfolder
(`gitkeep = TRUE`, the default), and then calls `dw_check_deposit`. It
returns the input manifest: `file`, `path`, `sha256`, `origin`, `teams`, `z`.

`dw_check_deposit` passes a file when an identical copy exists on Teams or Z:
and no existing copy differs; Z: being unmounted is fine when Teams matches.
Failures stop with a `[cso_toolkit.dw_check_deposit]` envelope listing each
file's Teams / Z: status (`match`, `differs`, `missing`, `no access`);
`stop_on_fail = FALSE` returns the report instead.

Both functions only read the deposit and write only under `local_root`, so
they behave identically in producer and reviewer sessions. For a gitignored
inputs folder, add `!<rel_dir>/**/` and `!<rel_dir>/**/.gitkeep` exceptions so
Git tracks the placeholders. Python: the same functions and arguments
(`cso_toolkit.dw_fetch_inputs`, `dw_check_deposit`), returning DataFrames.
Stata: `dw_fetch_inputs, localroot() reldir()` and `dw_check_deposit`
(`nocopy`, `nogitkeep`, `nostop`), results in `r()` and, with `frame()`, a
frame; `r(inputs)` feeds `dw_save, inputs()`. `dw_stage` stages a canonical
input into a Stata reviewer's sandbox with the same `.staged.json` sidecar.

## `dw_provenance_read(path)` and `dw_provenance_diff(previous, current)`

Run-level comparison of two `dw_save()` outputs through their
`.provenance.json` sidecars. Read the previous sidecar **before** the new run
overwrites the output:

```r
previous <- dw_provenance_read(out_csv)          # NULL on the first run
dw_save(result, path = out_csv,
        metadata = list(inputs = manifest[, c("file", "sha256", "origin")]))
run <- dw_provenance_diff(previous, out_csv)
run$status   # "reproduced", "output_changed", "inputs_changed",
             # "first_run" or "no_input_record"
```

Inputs are compared through `metadata$inputs` (one row per input with `file`
and `sha256`; the `dw_fetch_inputs()` manifest has that shape) and outputs
through the sidecars' `sha256`. `output_changed` (same inputs, different
output) warns with a `[cso_toolkit.dw_provenance_diff]` envelope;
`inputs_changed` returns `inputs_added`, `inputs_removed` and
`inputs_changed`. Follow with `dw_compare()` for the records that moved.
Python: the same functions (`dw_provenance_read` returns a dict, with
`metadata["inputs"]` as a DataFrame). Stata: `dw_provenance_read` and
`dw_provenance_diff`, results in `r()`; `dw_save, inputs()` writes the input
record.
