# python/src/ — Python helpers

Python port of the R helpers in [`r/R/`](https://github.com/unicef-drp/cso-toolkit/tree/main/r/R/).  Same behaviour
contract; mode-aware path routing, frozen external-API fetches,
provenance sidecars, and version-drift detection.

## Layout

Vendored, not pip-installed (mirrors the R "copy into `00_functions/`"
pattern).  Drop the entire `python/src/` directory into your consumer
repo as `00_functions/python/cso_toolkit/`, then:

```python
import sys
sys.path.insert(0, "00_functions/python")    # makes `cso_toolkit` importable
from cso_toolkit import dw_save, dw_use      # core IO
from cso_toolkit import dw_api_fetch         # frozen external API
from cso_toolkit import _state as cso_state
```

List the copy in `00_functions/python/.toolkit_manifest.yml` as the one folder
entry `cso_toolkit/` under `vendored:`; `cso_toolkit_sync()` then updates
it from a release tag.

Configure session state once at profile load:

```python
cso_state.configure(
    teamsWrkData="/path/to/wrk",
    teamsRawData="/path/to/raw",
    teamsWrkDataCanonical="/path/to/wrk-canonical",
    teamsRawDataCanonical="/path/to/raw-canonical",
    teamsFolderCanonical="/path/to/teams-canonical",
    dw_mode="reviewer",                       # or "producer"
    dw_apis_allowed=False,                    # True in producer
)
```

## Modules

| Module                          | Public entry points |
| ------------------------------- | ------------------- |
| `dw_io.py`                      | `dw_save`, `dw_use`, `dw_compare`, `dw_merge`, `dw_isid`, `dw_verify_z`, `dw_resolve_path`, `dw_is_canonical` |
| `dw_api.py`                     | `dw_api_fetch`, `dw_use_fetch`, `dw_api_inventory` |
| `dw_deposit.py`                 | `dw_fetch_inputs`, `dw_check_deposit` (inputs kept out of Git, from the Teams / Z: deposit) |
| `dw_places.py`                  | `dw_sync_places`, `dw_commit_manifests` (projects that set `places` in `cso_project.yml`) |
| `dw_review.py`                  | `dw_replace_z` (a reviewer replaces an old copy on Z: with the deposit's file) |
| `dw_download.py`                | `dw_download_raw`, `dw_download_files` (original source files, as published, into the raw data folder) |
| `dw_provenance.py`              | `dw_provenance_read`, `dw_provenance_diff` (did this run reproduce the last one?) |
| `cso_toolkit_sync.py`           | `cso_toolkit_check`, `cso_toolkit_diff`, `cso_toolkit_pull`, `cso_toolkit_sync`, `cso_toolkit_update` |
| `aggregate_data.py`             | `dw_aggregate_data`, `dw_aggregate_data_v2`, `dw_generate_agg_footnote`, `dw_apply_time_window` |
| `dw_nestweight.py`              | `dw_nestweight` |
| `dw_pop.py`                     | `dw_pop` (World Bank population wrapper) |
| `generate_markdown_report.py`   | `dw_generate_markdown_report`, `dw_process_all_csv_files` |
| `create_sector_script.py`       | `dw_create_sector_script`, `create_dw_sector_script` |
| `profile_helpers.py`            | `dw_profile_create`, `dw_profile_review` |
| `test_scripts.py`               | `dw_test_scripts` (audits Python scripts for raw IO / HTTP calls) |
| `_state.py`                     | `configure`, `_get` (session-level state) |

## Behaviour parity with the R helpers

Each `.py` module mirrors its `.R` counterpart in:

- **Path resolution** — same `kind = "wrk" | "raw" | "meta"` matrix,
  same `name` / `sector` / `vintage` keyword arguments.
- **Mode contract** — `dw_save` raises `PermissionError` (Python analogue
  of R's `stop()`) when a reviewer-mode write would land under canonical
  without `allow_canonical_write=True`.
- **Z: drive mirror** — automatic carbon-copy on canonical writes;
  non-blocking size-check on canonical reads.
- **Provenance sidecar** — same JSON schema (`path`, `format`,
  `written_at`, `user`, `dw_mode`, `vintage`, `sha256`, `isid`,
  `schema`, optional `metadata`).
- **Auto-dispatch on extension** — `.csv` / `.tsv` / `.txt` / `.xlsx` /
  `.parquet` / `.dta` / `.json` / `.yaml`, plus the Python additions
  `.pkl` / `.pickle` (Python analogue of R's `.rds`).

## Dependency matrix

Core (always required):

```text
pandas>=2.0
numpy>=1.24
```

Format-specific (lazy-imported; only loaded when you call the
corresponding writer / reader):

| Format       | Package        |
| ------------ | -------------- |
| `.xlsx`      | `openpyxl`     |
| `.parquet`   | `pyarrow`      |
| `.yaml`      | `PyYAML`       |

API-specific (lazy-imported by `dw_api_fetch`):

| `api=` value         | Package         |
| -------------------- | --------------- |
| `"uis"` / `"http"` / `"json_get"` / `"sdmx_codelist"` / `"unsd_sdg"` / `"github_raw"` | `requests` |
| `"sdmx"` / `"ilo"`   | `sdmx1` (provides the `sdmx` import name) |
| `"wb"` | `requests`  |

## See also

- [Top-level README](https://github.com/unicef-drp/cso-toolkit/blob/main/README.md) — toolkit overview + architecture
  diagram.
- [`python/README.md`](https://github.com/unicef-drp/cso-toolkit/blob/main/python/README.md) — Python package overview (install,
  layout, quick start, testing).
- [NEWS.md / Changelog](https://github.com/unicef-drp/cso-toolkit/blob/main/NEWS.md) — per-release notes.
- Sibling implementations: [`r/R/README.md`](https://github.com/unicef-drp/cso-toolkit/blob/main/r/R/README.md)
  · [`stata/src/README.md`](https://github.com/unicef-drp/cso-toolkit/blob/main/stata/src/README.md).
