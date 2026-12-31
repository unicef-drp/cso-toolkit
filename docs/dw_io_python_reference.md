# `dw_io.py` reference

Python port of `r/R/dw_io.R`.  Same behaviour contract; mode-aware path
routing, Z: drive mirror, provenance sidecar emission.  Imports as
`from cso_toolkit import dw_save, dw_use, ...`.

See also: [`dw_io_reference.md`](dw_io_reference.md) for the R
counterpart.

## Behaviour matrix

| Function              | Producer session                                                                           | Reviewer session                                                                                  |
| --------------------- | ------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------- |
| `dw_save`             | Writes primary + fans out to BOTH Teams + Z: mirrors; hard-stops if neither is available    | Raises `PermissionError` on writes to canonical OR Z: paths (unless `allow_canonical_write=True`) |
| `dw_use`              | Local-first; falls back to canonical when missing (v0.3.0 preserved)                       | Network-first: Teams → Z: → repo-local (with provenance `warning`) → hard-stop                    |
| `dw_stage`            | Returns `path` unchanged; no I/O                                                           | Copies a canonical input (Z: first, else Teams) into the sandbox, hash-checked, and writes `<path>.staged.json`; later runs verify the copy and do not re-copy unless `overwrite=True` |
| `dw_resolve_path`     | Resolves via mode-aware roots                                                              | Resolves via mode-aware roots                                                                     |
| `dw_root`             | Returns the session's root for `kind` (`"wrk"`, `"raw"` or `"meta"`), or `None` when unset | Same                                                                                              |
| `dw_compare`          | Pure compute; no side effects                                                              | Pure compute; no side effects                                                                     |
| `dw_profile_diff`     | Pure compute on a `dw_compare` result: which columns changed, by how much, on which keys   | Same                                                                                              |
| `dw_merge`            | Pure compute; no side effects                                                              | Pure compute; no side effects                                                                     |
| `dw_isid`             | Pure compute; no side effects                                                              | Pure compute; no side effects                                                                     |
| `dw_verify_z`         | Returns dict; no side effects                                                              | Returns dict; no side effects                                                                     |
| `dw_is_canonical`     | Returns bool; no side effects                                                              | Returns bool; no side effects                                                                     |
| `dw_default_unicef_allowlist` | Returns the default URL patterns for the remote-URL freeze; no side effects        | Same                                                                                              |
| `dw_fetch_inputs`     | Reads the Teams / Z: deposit; copies missing inputs into `local_root` (with `copy=True`), verifies each by SHA-256, returns the input manifest | Same: it only reads the deposit and only writes under `local_root` |
| `dw_check_deposit`    | Compares local inputs with their deposit copies by size and SHA-256; raises when one fails (unless `stop_on_fail=False`) | Same: read-only                                                   |
| `dw_provenance_read`  | Reads an output's `.provenance.json`; `None` when there is none                             | Same                                                                                              |
| `dw_provenance_diff`  | Compares the sidecars of two runs and returns a `status`; writes nothing                    | Same                                                                                              |
| `dw_collaboration`    | Returns `"single-producer"` or `"multi-producer"` from `cso_project.yml` (no file: single-producer); cached for the session | Same                                                 |
| `dw_set_collaboration`| Writes `cso_project.yml` and, with `baseline=True`, adds a `baseline` object to existing sidecars | Raises `PermissionError`: the call writes                                                   |
| `dw_current_user`     | Returns the name recorded in the files the toolkit writes: `CSO_USER_ID`, else the login    | Same                                                                                              |
| `dw_toolkit_version`  | Returns the toolkit version, `"0.25.0"` in this release                                    | Same                                                                                              |

The package exports more than this file covers (`__all__` in
[`python/src/__init__.py`](../python/src/__init__.py)); the API functions
are in [`dw_api_python_reference.md`](dw_api_python_reference.md).

## Extension dispatch

| Extension                   | Writer                              | Reader                          | Notes                                       |
| --------------------------- | ----------------------------------- | ------------------------------- | ------------------------------------------- |
| `.csv` / `.tsv` / `.txt`    | `pandas.DataFrame.to_csv`           | `pandas.read_csv`               | Defaults: `na_rep=""`, `index=False`        |
| `.csv.gz` / `.tsv.gz`       | `to_csv` into `gzip.GzipFile(mtime=0)` (same bytes every run) | `pandas.read_csv` (auto-detect) | Set `compress=True` to add `.gz` suffix     |
| `.xlsx`                     | `openpyxl` (`pd.ExcelWriter`)       | `pd.read_excel(engine="openpyxl")` | DF, dict-of-DF, or `openpyxl.Workbook`     |
| `.xlsm`                     | not written (the macros would be lost) | `pd.read_excel(engine="openpyxl")` | Read like `.xlsx`; the macros are ignored |
| `.pkl` / `.pickle`          | `pickle.dump`                       | `pickle.load`                   | Python analogue of R's `.rds`               |
| `.dta`                      | `pandas.DataFrame.to_stata`         | `pandas.read_stata`             | For Stata interchange                       |
| `.parquet`                  | `pandas.DataFrame.to_parquet`       | `pandas.read_parquet`           | Requires `pyarrow`                          |
| `.json`                     | `json.dump` (DF: `to_json`)         | `json.load`                     | Pretty-printed; `default=str` fallback      |
| `.yml` / `.yaml`            | `yaml.safe_dump`                    | `yaml.safe_load`                | Requires `PyYAML`                           |

## Mode contract

`dw_save` raises `PermissionError` when ALL of the following are true:

1. The resolved write path lies under a canonical root (test via
   `dw_is_canonical(path)`) **OR** under the configured Z: drive root
   (`_state.dwZDrive`).
2. The session's `_state.dw_mode` is `"reviewer"`.
3. The caller did not pass `allow_canonical_write=True`.

The Z: branch is new in v0.4.0 — v0.3.0 only refused canonical writes.

`dw_save` ALSO raises `PermissionError` in **producer** mode when neither
the Teams canonical nor the Z: drive mirror is configured / reachable.
Producer outputs are redundant by design; the helper refuses to ship a
write that lives only on the producer's laptop.

`dw_save` raises `FileExistsError` if the primary, or (for a producer
or Database Manager bootstrap write) its Teams or Z: mirror, already
exists and the overwrite gate is closed. The default,
`overwrite=None`, closes it except for a reviewer's sandbox target (as in
R; a canonical or Z: target stays closed even with
`allow_canonical_write=True`). Pass `overwrite=True` to replace.

The intent: reviewer sessions keep the canonical deposit read-only, so
vintage permanence is preserved. Reviewer writes go to the sandbox
(which the profile resolves the same path-globals to).

## Z: drive + Teams integration

Every successful producer `dw_save` fans out the primary file AND its
`.provenance.json` sidecar to two redundant mirrors:

* **Teams canonical** — derived from the `teams*Data -> teams*DataCanonical`
  prefix map. Skipped silently when the primary already lies under
  canonical (DBM bootstrap case).
* **Z: drive** — derived from the Teams canonical equivalent and the
  configured `_state.dwZDrive`. Skipped when `dw_z_available=False`.

Each mirror is non-blocking — failures emit envelope-shaped
`warnings.warn` and do not roll back the primary write.

`dw_use` reads also use both mirrors, with order driven by mode:

* **Producer / unknown mode** (v0.3.0 preserved) — local-first: try the
  literal path; fall back to canonical equivalent when missing.
* **Reviewer mode** — network-first: try Teams → Z: → repo-local
  (with provenance warning) → hard-stop. The local fallback warning is
  the auditable signal that the reviewer is reading a copy of unverified
  provenance.

The Z: integrity check (`dw_verify_z`) still runs on `dw_use` canonical
reads as in v0.3.0.

## Provenance sidecar

Every `dw_save` emits `<path>.provenance.json`, unless
`provenance=False`:

```json
{
  "path": "...",
  "format": "csv",
  "written_at": "2026-05-25T14:23:11Z",
  "user": "jdoe",
  "dw_mode": "producer",
  "written_with": {"language": "Python", "version": "3.14.0", "toolkit": "0.21.0"},
  "vintage": "2026-05",
  "sha256": "...",
  "isid": ["DATAFLOW", "REF_AREA", ...],
  "schema": {"rows": 12345, "cols": 8, "columns": [...]},
  "metadata": { "title": "...", "producer": "...", "sources": [...] }
}
```

`metadata` is merged from the user-supplied `metadata=` argument; the
key is absent when none is passed. `schema` is filled for a DataFrame
and is `{}` for any other object.

In a multi-producer project (`cso_project.yml` sets
`collaboration: multi-producer`), `dw_save` adds these keys after
`schema`. A single-producer project has none of them.

```json
{
  "collaboration": "multi-producer",
  "previous_sha256": "...",
  "previous_user": "...",
  "previous_written_at": "2026-05-24T09:10:11Z",
  "git_branch": "...",
  "git_commit": "...",
  "takeover": {"user": "...", "at": "...", "overrode": ["out_of_band"]}
}
```

* `previous_sha256`, `previous_user` and `previous_written_at` describe
  the file being replaced: its hash on disk (else the hash in its old
  sidecar) and the old sidecar's `user` and `written_at`. They are
  `null` for a new file.
* `git_branch` and `git_commit` are those of the folder that holds the
  output; `null` when git gives no answer.
* `takeover` is written only with `takeover=True`. `overrode` lists the
  guards that fired: `"out_of_band"`, `"concurrent"`, both or none.

`dw_set_collaboration(baseline=True)` adds one more key, `baseline`
(`collaboration`, `at`, `by`), to the sidecars that existed before the
switch.

## Worked example

```python
from cso_toolkit import _state, dw_save, dw_use

_state.configure(
    teamsWrkData="/data/wrk",
    teamsRawData="/data/raw",
    teamsWrkDataCanonical="/data/wrk-canonical",
    teamsRawDataCanonical="/data/raw-canonical",
    dw_mode="producer",
    dw_apis_allowed=True,
)

import pandas as pd
df = pd.DataFrame({"REF_AREA": ["AGO", "BFA"], "OBS_VALUE": [0.5, 0.7]})

# Write — auto-dispatches on .csv, runs isid, writes provenance sidecar
path = dw_save(
    df,
    name="dw_ed_edu.csv", sector="ed", kind="wrk",
    isid=["REF_AREA"],
    metadata={
        "title": "Education indicators",
        "producer": "01_dw_prep/012_codes/ed/02_aggregate.py",
        "sources": ["UIS bulk SDG_092025"],
        "vintage": "2026-05",
    },
)

# Read back
df2 = dw_use(path)
```

## Error envelope

All errors raised by `dw_io` follow the three-part WHAT / WHY / HOW
shape:

```
[cso_toolkit.dw_save] WRITE_NOT_ALLOWED: Reviewer mode forbids writes to canonical (Teams) deposit: /path
  Reviewer sessions must keep canonical + Z: deposits read-only to preserve
  vintage permanence; writes go to the sandbox.
  Fix:
    1. Resolve a sandbox path instead (the profile's teamsWrkData usually
       points there in reviewer mode), OR
    2. If this is a deliberate Database Manager bootstrap, pass
       `allow_canonical_write=True` to bypass the guard.
```

The leading `[cso_toolkit.<func>]` prefix lets you `grep` the project
for sites that hit a given error class.

## Sector migration checklist

When porting a sector script from raw pandas IO to cso-toolkit:

1. Replace every `pd.read_csv` / `df.to_csv` / `pd.read_excel` /
   `df.to_excel` / `pickle.dump` / `pickle.load` with `dw_use` /
   `dw_save`.
2. Replace `df.merge(other, ...)` with `dw_merge(df, other, by=[...],
   how="m:1")` for joins that should have a cardinality assertion.
3. Add an `isid=[...]` argument to `dw_save` calls that produce
   warehouse-shaped outputs.
4. Add a `metadata={"title": ..., "producer": __file__, "sources":
   [...]}` argument to make the provenance sidecar self-describing.
5. Run `cso_toolkit.dw_test_scripts(<sector_folder>, error_on_violation=True)`
   in CI to catch regressions.
