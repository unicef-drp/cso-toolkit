# `dw_api.py` reference

Python port of `r/R/dw_api.R`.  Companion to
[`dw_io_python_reference.md`](dw_io_python_reference.md).

See also: [`dw_api_reference.md`](dw_api_reference.md) for the R
counterpart.

## Behaviour matrix

| Function           | Producer, a frozen copy | Producer, no copy | Reviewer, a frozen copy | Reviewer, no copy |
| ------------------ | ----------------------- | ----------------- | ----------------------- | ----------------- |
| `dw_api_fetch`     | Checks it and reads it  | Fetches live, freezes, reads the copy back | Checks it and reads it | `PermissionError` |
| `dw_use_fetch`     | Checks it and reads it  | `FileNotFoundError` | Checks it and reads it | `FileNotFoundError` |
| `dw_api_inventory` | Lists the copies        | Lists the copies  | Lists the copies        | Lists the copies  |

A live call needs `dw_mode` to be `"producer"` and `dw_apis_allowed` to be
`True`; the profile sets both.

`overwrite=True` on `dw_api_fetch` forces a live fetch even when a copy
exists (producer only; a reviewer session raises `PermissionError`).

`dw_use_fetch(api, fetch_key, ..., script=None)` (from v0.23.0) reads a saved
fetch and never calls the API, for a script that only uses it. When there is no
copy it raises `FILE_NOT_FOUND` and names `script`. It is the way to read the
copies of `json_get` and `http`.

`dw_api_cached` was removed in v0.21.0: use `dw_api_fetch` with the same api
and key.

`takeover=True` on `dw_api_fetch` matters only in a multi-producer
project (`cso_project.yml`). It is passed on to `dw_save`, so that
`overwrite=True` can replace a copy that was changed outside `dw_save` or
written by another user after this session started.

## A source of your own

```python
dw_api_fetch("my_source", "births_2025",
             fetch=lambda: my_download(year=2025), request={"year": 2025})
```

`fetch` takes no arguments and returns a DataFrame. It is called only where a
live call is allowed, and the copy follows the rules above. `request` says what
it asks for; a later call with another request raises `FETCH_REQUEST_DIFFERS`.

## The copy an overwrite replaces

`overwrite=True` keeps the copy it replaces, with its record, in
`_superseded/` beside it, in the deposit too, and never deletes it. The new
record names it in `metadata["previous_fetch"]` (`sha256`, `user`,
`fetched_at`, `kept_as`), and the note `FETCH_REPLACED` says so. When the
answer is the same as before, only the record is kept.
`dw_api_fetch(api, key, fetched_at="2026-12-01")` reads an earlier copy, in
any mode, and never calls the API; a reviewer reads the deposit's copies when
it has any. Two copies of the same second are told apart by the start of their
SHA-256: `"2026-12-01T05:31:00Z__4a7f58ea"`.

## What is checked before a copy is read

- **The file.** Its SHA-256 must be the one in its record, or the call raises
  `DwError` with the code `FETCH_COPY_CHANGED`. A copy without a record is
  read with the warning `FETCH_NO_RECORD`.
- **The deposit.** A copy read from the session's own raw data folder that the
  deposit does not have, or has in another version, is read with the warning
  `FETCH_NOT_DEPOSITED`.
- **The request.** What the call asks for must be what was frozen under the
  key, or it raises `DwError` with the code `FETCH_REQUEST_DIFFERS`, which
  names the argument. Use a new `fetch_key`, `overwrite=True` as the producer,
  or `ignore_args="end_date"` for an argument that is meant to change. A call
  with only `api` and `fetch_key` compares nothing. What cannot be compared is
  said with `FETCH_REQUEST_NOT_COMPARED`.
- **The format.** A `.pkl` copy of before v0.21.0 still reads. A producer's
  read writes it in the open format beside it, in the producer's raw data
  folder, and keeps the old file (`FETCH_OLD_FORMAT`).

`DwError` has `.code` and `.dw`, a dict with the fields of `dw_warnings()`.

## Supported APIs

| `api=` value         | Helper                       | Lazy-imported package | Frozen as     |
| -------------------- | ---------------------------- | --------------------- | ------------- |
| `"uis"`              | UNESCO UIS REST              | `requests`            | `csv`         |
| `"sdmx"`             | Generic SDMX                 | `sdmx1`               | `csv`         |
| `"sdmx_codelist"`    | UNICEF SDMX codelist         | `requests`            | `csv`         |
| `"wb"`               | World Bank WDI               | `requests`            | `csv`         |
| `"ilo"`              | ILO SDMX                     | `sdmx1`               | `csv`         |
| `"unsd_sdg"`         | UNSD SDG API                 | `requests`            | `csv`         |
| `"github_raw"`       | Pinned-commit raw.githubusercontent.com | `requests` | `csv`, `tsv` or `json`, as the file; else `txt` |
| `"http"`             | Generic HTTP GET → text      | `requests`            | `txt`         |
| `"json_get"`         | Generic JSON GET → parsed    | `requests`            | `json`        |
| `"csv"`              | Flat CSV at a URL → data frame | `requests`          | `csv`         |

`"wb_indicators"` was removed in v0.21.0: read the list with
`wbgapi.series.info()` and keep it with `dw_save()`.

`overwrite=False` (default) checks the sandbox path first, then the
canonical path as a read fallback.

## Where the copies are

```text
<teamsRawData>/_apis/<api>/<fetch_key>.<ext>
<teamsRawData>/_apis/<api>/<fetch_key>.<ext>.provenance.json
```

The sidecar records what the copy contains and how it was obtained:

```json
{
  "path": ".../sdmx_codelist_UNICEF_CL_RESIDENCE_1_0.csv",
  "format": "csv",
  "written_at": "2026-05-25T14:23:11Z",
  "user": "jpazvd",
  "dw_mode": "producer",
  "sha256": "...",
  "schema": {"rows": 4, "cols": 3, "columns": ["code", "name", "description"]},
  "metadata": {
    "api": "sdmx_codelist",
    "fetch_key": "sdmx_codelist_UNICEF_CL_RESIDENCE_1_0",
    "fetched_at": "2026-05-25T14:23:11Z",
    "elapsed_secs": 0.412,
    "refresh_flag": false,
    "fetch_args": {"agency": "UNICEF", "codelist": "CL_RESIDENCE"},
    "request": {"agency": "UNICEF", "codelist": "CL_RESIDENCE", "version": "1.0"},
    "request_sha256": "..."
  }
}
```

## Reviewer-mode lockout

In a reviewer session, or without `_state.dw_apis_allowed`, when there is no copy,
`dw_api_fetch` raises `PermissionError`:

```text
[cso_toolkit.dw_api] NETWORK_NOT_ALLOWED: Reviewer mode forbids live API calls.
  Call:   dw_api_fetch('sdmx_codelist', fetch_key='sdmx_codelist_UNICEF_CL_RESIDENCE_1_0')
  Why: no frozen copy at /data/raw-canonical/_apis/sdmx_codelist/sdmx_codelist_UNICEF_CL_RESIDENCE_1_0.csv
  Fix:
    1. The expected workflow is that a Database Manager has already frozen the
       answer under teamsRawDataCanonical/_apis/. Verify the file exists at the path above.
    2. If you ARE the producer, switch modes:
       from cso_toolkit import _state
       _state.configure(dw_mode="producer", dw_apis_allowed=True)
```

## HTTP error envelope

The `requests`-based fetchers (`uis`, `sdmx_codelist`, `wb`, `unsd_sdg`,
`github_raw`, `http`, `json_get`, `csv`) route through `_http_call`;
`sdmx` and `ilo` raise the errors of `sdmx1`. `_http_call` translates
`requests.RequestException` subclasses into the same three-part
envelope (Timeout / Connection / HTTPError → wrapped with URL, status,
body snippet, and a fix hint).

## Worked example: UNICEF SDMX codelist

```python
from cso_toolkit import _state, dw_api_fetch

_state.configure(
    teamsRawData="/data/raw",
    teamsRawDataCanonical="/data/raw-canonical",
    dw_mode="producer",
    dw_apis_allowed=True,
)

codebook = dw_api_fetch(
    api="sdmx_codelist",
    agency="UNICEF",
    codelist="CL_RESIDENCE",
    version="1.0",
    fetch_key="sdmx_codelist_UNICEF_CL_RESIDENCE_1_0",
)
# codebook.columns == ["code", "name", "description"]
```

## Inventory and replacing a copy

```python
from cso_toolkit import dw_api_inventory, dw_api_fetch

# What is frozen?
inv = dw_api_inventory()
# DataFrame: api / fetch_key / ext / size_bytes / mtime / fetched_at / age_days / path
# history=True also lists the earlier copies, with fetched_by / sha256 / current

# Fetch one again and replace the copy (producer only)
new = dw_api_fetch(
    api="wb",
    indicator=["SE.LPV.PRIM"],
    start_date=2000,
    end_date=2025,
    fetch_key="wb_learning_poverty_primary",
    overwrite=True,
)
```

## Sector migration checklist

When porting a sector script away from raw API calls:

1. Replace every `requests.get(...)`, `httpx.get(...)`,
   `sdmx.Client(...)`, `wbgapi.data.fetch(...)`, etc. with
   `dw_api_fetch(api=..., fetch_key=..., ...)`.
2. Pick a stable, snake_case `fetch_key` — it becomes the
   file name, so prefer human-readable names like
   `wb_learning_poverty_primary` over hashes.
3. Stamp every load-bearing fetch with `metadata=`:
   `{"reason": "...", "ticket": "JIRA-123", "vintage": "2026-05"}`.
4. Run `cso_toolkit.dw_test_scripts(<sector_folder>, error_on_violation=True)`
   to confirm no raw network calls remain.
