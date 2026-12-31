# python/ — cso-toolkit (Python)

Python implementation of the [cso-toolkit](../) IO + API + sync
contract. It follows the [R](../r/) reference. The functions still in
R only, `dw_run` with its helpers and the indicator register, are listed
in the handbook's coverage matrix.
The [Stata](../stata/) sibling covers a smaller subset.

## Package metadata

Defined in [`pyproject.toml`](pyproject.toml):

- **Name** — `cso-toolkit`
- **Version** — the repository release it ships with (`version` in
  `pyproject.toml`; `cso_toolkit.__version__` at run time)
- **Requires** — Python >= 3.9
- **License** — MIT
- **Type-hint coverage** — full; ships [`src/py.typed`](src/py.typed)
  per PEP 561 so type-checkers respect the annotations when consumers
  vendor the package.

## Installation

Vendoring is the **production model** (drop `python/src/` into a
consumer repo's `00_functions/python/cso_toolkit/`). `pip install -e` is
supported for development.

### Option A — vendor into a consumer repo (production)

Copy `python/src/` into the consumer's `00_functions/python/cso_toolkit/`, then:

```python
import sys
sys.path.insert(0, "00_functions/python")    # makes `cso_toolkit` importable
from cso_toolkit import dw_save, dw_use, dw_api_fetch
from cso_toolkit import _state as cso_state
```

Pin the version in `00_functions/python/.toolkit_manifest.yml`. A
repository that also runs R or Stata has a folder and a manifest for each,
at the same release:

```yaml
source: "unicef-drp/cso-toolkit"
pulled_version: "vX.Y.Z"
pulled_date: "YYYY-MM-DD"
vendored:
  - cso_toolkit/        # the whole package: python/src/ at the tag
```

With the folder entry `cso_toolkit/`, `cso_toolkit_diff()` reports,
and `cso_toolkit_pull()` and `cso_toolkit_sync()` update, the package copy
from a release tag like any other vendored file: files new in the release
are added, and files the release no longer has are kept and reported.
`cso_toolkit_update()` does the whole update, up to the commit, and
deletes the files the release no longer has.

See [`templates/.toolkit_manifest.yml`](../templates/.toolkit_manifest.yml)
for the full schema and [`src/README.md`](src/README.md) for the
per-module catalogue.

### Option B — `pip install -e` (development)

```bash
pip install -e python/
# or with optional API libraries:
pip install -e "python/[all]"
```

Available extras: `excel` (openpyxl), `parquet` (pyarrow), `yaml`
(PyYAML), `http` (requests), `sdmx` (sdmx1), `worldbank` (requests),
`test` (pytest), `all` (everything).

## Layout

```text
python/
├── pyproject.toml          # package metadata + optional-dependency groups
├── src/                    # vendored as 00_functions/python/cso_toolkit/
│   ├── README.md           # per-module catalogue (vendoring view)
│   ├── __init__.py         # the public functions and their dw_ aliases; __version__
│   ├── py.typed            # PEP 561 marker
│   ├── _state.py           # session state (configure / _get)
│   ├── dw_io.py            # IO contract: dw_save, dw_use, dw_compare, dw_stage, ...
│   ├── dw_api.py           # frozen external APIs (the api= keys)
│   ├── dw_deposit.py       # dw_fetch_inputs, dw_check_deposit
│   ├── dw_provenance.py    # dw_provenance_read, dw_provenance_diff
│   ├── dw_project.py       # collaboration model (cso_project.yml)
│   ├── cso_toolkit_sync.py # check / diff / pull / sync / update
│   ├── aggregate_data.py   # dw_aggregate_data_v2, dw_apply_time_window, footnotes
│   ├── dw_nestweight.py
│   ├── dw_pop.py
│   ├── generate_markdown_report.py
│   ├── create_project.py   # create_research_project, create_official_stats_project
│   ├── create_sector_script.py
│   ├── profile_helpers.py  # dw_profile_create, dw_profile_review
│   ├── test_scripts.py     # the contract auditor
│   └── templates/          # copied from the repository's templates/ by tools/sync_templates.py
└── tests/                  # pytest suite: python -m pytest python/tests
    └── manual/             # smoke and error-envelope scripts, run by hand
```

## Quick start

```python
import pandas as pd
from cso_toolkit import _state as cso_state, dw_save, dw_use

# 1. Configure session state (normally done by profile_<repo>.py)
cso_state.configure(
    teamsWrkData="/path/to/wrk",
    teamsRawData="/path/to/raw",
    teamsWrkDataCanonical="/path/to/wrk-canonical",
    teamsRawDataCanonical="/path/to/raw-canonical",
    dw_mode="producer",
    dw_apis_allowed=True,
)

# 2. Use the contract
df = pd.DataFrame({"REF_AREA": ["AGO", "BFA"], "OBS_VALUE": [0.5, 0.7]})
out_path = dw_save(
    df,
    name="dw_ed_edu.csv", sector="ed", kind="wrk",
    isid=["REF_AREA"],
    metadata={
        "title": "Education indicators",
        "producer": "01_dw_prep/012_codes/ed/example.py",
        "sources": ["UIS bulk SDG_092025"],
        "vintage": "2026-05",
    },
)
# Writes the CSV + a sibling `.provenance.json` sidecar.

# 3. Read back
warehouse = dw_use(name="dw_ed_edu.csv", sector="ed", kind="wrk")
```

## Mode contract (Python side)

`dw_save` raises `PermissionError` when reviewer-session writes would
land under canonical, unless `allow_canonical_write=True` is passed.
`dw_api_fetch` similarly raises `PermissionError` when the frozen copy is
missing and `_state.dw_apis_allowed` is `False`. The full contract is
documented in
[`docs/mode_contract_integration.md`](../docs/mode_contract_integration.md)
and [`docs/roles_and_workflow.md`](../docs/roles_and_workflow.md).

## Error envelope

Errors carry a `[cso_toolkit.<func>]` prefix, say what went wrong,
and end with a `Fix:` line; most also give the reason. For example:

```text
[cso_toolkit.dw_save] WRITE_NOT_ALLOWED: Reviewer mode forbids writes to canonical (Teams) deposit: /path
  Reviewer sessions must keep canonical + Z: deposits read-only to preserve
  vintage permanence; writes go to the sandbox.
  Fix:
    1. Resolve a sandbox path instead (the profile's teamsWrkData usually
       points there in reviewer mode), OR
    2. If this is a deliberate Database Manager bootstrap, pass
       `allow_canonical_write=True` to bypass the guard.
```

The leading `[cso_toolkit.<module.func>]` prefix is grep-friendly. HTTP
failures in `dw_api_fetch` are wrapped with URL + status + body
snippet so upstream-shape changes are debuggable; sensitive keys
(`token`, `headers`, `api_key`, `password`, …) in `fetch_args` are
redacted before they reach the `.provenance.json` sidecar.

## Testing

```bash
# The pytest suite, from the repository root
pip install -e "python/[yaml,excel,parquet,http,test]"
python -m pytest python/tests
```

The suite is `python/tests/test_*.py`. It imports `cso_toolkit`, so the
package must be importable: the editable install above does that. CI
(`.github/workflows/python-tests.yml`) runs it on `ubuntu-latest`,
`macos-latest` and `windows-latest` with Python 3.11, on every push and
pull request to `main` or `develop`, except a change that touches only
`docs/`.

The scripts in `python/tests/manual/` are run by hand; pytest does not
collect them:

```bash
# In-process smoke test
python python/tests/manual/smoke_test.py

# Error-envelope contract test
python python/tests/manual/error_envelope_test.py
```

Both are dependency-free in the read paths (no network, no R) — they
bootstrap the package under the name `cso_toolkit` in a tempdir and
exercise pure-function invariants.

## See also

- [Top-level README](../README.md) — overview, three-role contract,
  vendoring rationale, versioning.
- [NEWS.md / Changelog](../NEWS.md) — per-release notes; the Python
  port first shipped in `v0.3.0`.
- [`python/src/README.md`](src/README.md) — per-module catalogue (the
  vendoring view).
- [`docs/dw_io_python_reference.md`](../docs/dw_io_python_reference.md)
  — IO function reference.
- [`docs/dw_api_python_reference.md`](../docs/dw_api_python_reference.md)
  — API function reference.
- Sibling implementations of the same contract:
  - [`r/README.md`](../r/README.md) — R
  - [`stata/README.md`](../stata/README.md) — Stata
