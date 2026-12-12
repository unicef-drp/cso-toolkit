# cso-toolkit

[![R CMD check](https://github.com/unicef-drp/cso-toolkit/actions/workflows/r-check.yml/badge.svg?branch=develop)](https://github.com/unicef-drp/cso-toolkit/actions/workflows/r-check.yml)
[![Python tests](https://github.com/unicef-drp/cso-toolkit/actions/workflows/python-tests.yml/badge.svg?branch=develop)](https://github.com/unicef-drp/cso-toolkit/actions/workflows/python-tests.yml)
[![Conformance](https://github.com/unicef-drp/cso-toolkit/actions/workflows/conformance.yml/badge.svg?branch=develop)](https://github.com/unicef-drp/cso-toolkit/actions/workflows/conformance.yml)
[![Python 3.9+](https://img.shields.io/badge/python-3.9+-blue.svg)](https://www.python.org/downloads/)
[![Stata 16+](https://img.shields.io/badge/Stata-16+-1a5276.svg)](https://www.stata.com/)
[![License: MIT (code) + CC BY 4.0 (docs)](https://img.shields.io/badge/license-MIT%20%2B%20CC--BY--4.0-blue)](LICENSE)
[![Tag](https://img.shields.io/github/v/tag/unicef-drp/cso-toolkit?label=tag)](https://github.com/unicef-drp/cso-toolkit/releases)
[![Handbook](https://img.shields.io/badge/handbook-online-0b7a75.svg)](https://unicef-drp.github.io/cso-toolkit/handbook/)

**Trilingual R, Python and Stata library, with its handbook, for reproducible official statistics at the UNICEF Chief Statistician Office**

The **cso-toolkit** gives the UNICEF Chief Statistician Office (CSO),
within the Office of Strategy and Evidence (OSE), one contract for
reading, writing, comparing and merging data, calling external APIs,
and keeping producer and reviewer work apart, implemented in **R**,
**Python** and **Stata** and vendored into the repositories that use it.
**[The CSO Handbook](https://unicef-drp.github.io/cso-toolkit/handbook/)**
documents the contract once for all three languages.

| Component | Folder | Version | Requires | README | Changelog |
|---|---|---|---|---|---|
| **R** package `csotoolkit` | [`r/`](r/) | 0.15.0 | R | [r/README.md](r/README.md) | [NEWS.md](NEWS.md) |
| **Python** package `cso_toolkit` | [`python/`](python/) | 0.15.0 | Python 3.9+ | [python/README.md](python/README.md) | [NEWS.md](NEWS.md) |
| **Stata** commands | [`stata/`](stata/) | 0.15.0 | Stata 16+ | [stata/README.md](stata/README.md) | [NEWS.md](NEWS.md) |
| **The CSO Handbook** | [`book/`](book/) | 0.15.0 | — | [online](https://unicef-drp.github.io/cso-toolkit/handbook/) | [NEWS.md](NEWS.md) |

The three libraries and the handbook ship together in one release and
carry one version number. What each language implements is in the
handbook's [coverage matrix](https://unicef-drp.github.io/cso-toolkit/handbook/appendices/a-coverage-matrix.html).

---

## TL;DR

- One way to **read, write, compare, and merge** data — auto-dispatched
  by file extension; writes emit a `.provenance.json` sidecar by
  default (`sha256`, schema, user, timestamp, metadata; opt out with
  `provenance = FALSE`; `.RData` / `.rda` writes skip the sidecar).
- One way to **hit external APIs** — UIS, SDMX, World Bank, ILO,
  UNSD-SDG, GitHub-raw — with a deposit cache and a reviewer-mode
  lockout that physically prevents network calls.
- **Producer / reviewer** is a session-level mode, not a per-call
  argument; the contract is enforced at every wrapped call site, not
  by convention.
- Same behaviour across **R**, **Python**, and **Stata**; vendored
  into consumer repos via a 1-line manifest pin, not installed over
  the network.

## Quality control

All three libraries are held to the same checks. Pull requests run
them, and a release is tagged only on a commit whose parity
certificate passes. The table says which check covers which library
and where it runs; [Testing and CI](#testing-and-ci) and the handbook
chapters [How the tests are organised](https://unicef-drp.github.io/cso-toolkit/handbook/chapters/testing.html)
and [How the three languages stay in step](https://unicef-drp.github.io/cso-toolkit/handbook/chapters/parity.html)
give the detail.

| Check | R | Python | Stata | Where it runs |
|---|---|---|---|---|
| **Unit tests**: each function's results, options and refusals | `testthat` (`r/tests/testthat/`) | `pytest` (`python/tests/`) | do-file suites (`stata/tests/`) | R and Python: CI on Windows, macOS and Linux. Stata: locally, in the parity certificate (CI runners have no Stata licence) |
| **Regression tests**: a fixed bug stays fixed; new ones are named `REG-<issue>` in every language | ✓ | ✓ | ✓ | With the unit tests |
| **Error envelopes**: every refusal says what failed, why, and how to fix it (`[cso_toolkit.<function>] …`) | ✓ | ✓ | — | With the unit tests |
| **Package check** | `R CMD check`, target 0 errors / 0 warnings / 0 notes, on R release and devel | — | — | CI |
| **Coverage floor**: the share of code the tests run, which CI will not let fall | ≥ 90% of lines (`covr`) | ≥ 85% of lines and branches (`coverage.py`) | not measured | CI, Linux ([`tools/coverage_floors.json`](tools/coverage_floors.json)) |
| **Parity cases**: the same call gives the same result in every language that has the function | ✓ | ✓ | ✓ | `sh tools/certify --record` commits a certificate (`.parity/`); CI requires a passing one on pull requests into `main` |
| **Golden outputs**: expected results are committed files, so a change that moves every language the same way still shows | ✓ | ✓ | ✓ | In the parity cases ([`conformance/fixtures/expected/`](conformance/fixtures/expected/)) |
| **Conformance round trip**: R and Python process the shared fixture and agree within 1e-9 | ✓ | ✓ | — | CI |
| **API-surface lock**: a public function or argument cannot change without the lock file changing in the same pull request | ✓ | ✓ | ✓ | CI ([`api_surface.json`](conformance/fixtures/expected/api_surface.json)) |
| **Repository checks**: version stamps, parity case files, the handbook's generated tables and the shared test fixtures agree with the code | ✓ | ✓ | ✓ | `sh tools/check`, the pre-push hook, and CI |

## Table of contents

- [Quality control](#quality-control)
- [Motivation](#motivation)
- [Architecture at a glance](#architecture-at-a-glance)
- [Three roles, one contract](#three-roles-one-contract)
- [What's inside — by capability](#whats-inside--by-capability)
- [Quick start](#quick-start)
- [Install / vendor](#install--vendor)
- [Versioning and roadmap](#versioning-and-roadmap)
- [Testing and CI](#testing-and-ci)
- [Repository hygiene and CI for consumer repos](#repository-hygiene-and-ci-for-consumer-repos)
- [License and citation](#license-and-citation)

---

## Motivation

`cso-toolkit` exists to **facilitate the reproducibility and scalability
of analytics developed by the UNICEF Chief Statistician Office (CSO),
within the Office of Strategy and Evidence (OSE)**. Concretely, it does
three things:

1. **Encodes a single IO + API contract.** One way to read, write,
   compare, and merge data; one way to hit external APIs. Every call
   routes through wrappers that enforce provenance sidecars, uniqueness
   checks, and the producer / reviewer mode contract — so any analytics
   product can be rerun by someone other than its original author and
   yield the same numbers.

2. **Separates producer and reviewer mode at the session level.** The
   Database Manager (producer) pulls live APIs and deposits canonical
   artefacts; the reviewer reruns from those frozen artefacts and is
   physically prevented from touching the network. The contract is
   enforced by the toolkit at every wrapped call site, not by
   convention.

3. **Scales across sectors and projects.** The same helpers, the same
   templates, and the same audit functions are vendored into every
   sector codebase under the CSO, which means new sectors and new
   projects inherit the reproducibility floor for free instead of
   re-inventing it.

Why this matters in practice: a 2026 publication that cites
`dw_<sector>.csv` must, two years later, produce identical numbers
when re-run by a reviewer who has only the canonical deposit and the
vendored helpers — no network access, no upstream package drift, no
ambient `dplyr` version skew.

---

## Architecture at a glance

```mermaid
flowchart TD
    subgraph EXT["External data sources"]
        direction LR
        UIS[UIS]
        SDMX[SDMX]
        WB[World Bank]
        ILO[ILO]
        SDG[UNSD-SDG]
        GHR[GitHub-raw]
    end

    subgraph TK["cso-toolkit (this repo)"]
        direction TB
        IO["IO contract<br/>dw_save · dw_use<br/>dw_compare · dw_merge<br/>dw_isid · dw_verify_z<br/>dw_fetch_inputs · dw_check_deposit<br/>dw_read_provenance · dw_provenance_diff"]
        API["API contract<br/>dw_api_fetch<br/>dw_api_cached<br/>dw_api_inventory"]
        SYNC["Sync contract<br/>cso_toolkit_check<br/>cso_toolkit_pull"]
        AGG["Aggregation<br/>aggregate_data_v2<br/>apply_time_window<br/>dw_nestweight"]
        SCAF["Scaffolding<br/>create_profile<br/>create_sector_script<br/>review_profile · test_scripts"]
    end

    subgraph LANG["Language siblings (same contract)"]
        direction LR
        R["R<br/>r/R/"]
        PY["Python<br/>python/src/"]
        ST["Stata<br/>stata/src/"]
    end

    subgraph CONS["Consumer repos (vendored)"]
        direction TB
        DWP["DW-Production<br/>00_functions/"]
        SEC["Sector pipelines<br/>(ed, ws, nt, hva, pv, im, ...)"]
        CCRI["CCRI / geospatial<br/>(Python-side)"]
    end

    subgraph CANON["Canonical deposit"]
        direction LR
        TEAMS["Teams folder<br/>060.DW-MASTER/"]
        ZDRIVE["Z: drive<br/>(carbon-copy mirror)"]
        HELIX["data.unicef.org<br/>+ SDMX downstream"]
    end

    EXT -->|"producer mode<br/>(cached)"| API
    API --> TK
    IO --> TK
    SYNC --> TK
    TK -.->|"language-parallel<br/>implementations"| LANG
    LANG -->|"vendored<br/>.toolkit_manifest.yml"| CONS
    CONS -->|"producer<br/>deposits"| CANON
    CANON -.->|"reviewer<br/>reads (frozen)"| CONS
```

Three layered ideas:

- **The toolkit** (this repo) encodes the contract once. It groups its
  helpers into five capability families: **IO**, **external API**,
  **vintage sync**, **aggregation**, and **scaffolding / audit**.
- **Three language siblings** (R, Python, Stata) implement the same
  contract in idiomatic form for each language. Same function names,
  same `.provenance.json` schema, same mode-aware path routing, same
  error-envelope shape (`[cso_toolkit.<func>] WHAT / Why / Fix`).
- **Consumer repos** (DW-Production, sector pipelines, CCRI / geospatial)
  vendor the helpers into their own `00_functions/`. The producer
  deposits artefacts into the canonical Teams / Z: store; reviewers
  re-run against the frozen deposit without ever calling out.

---

## Three roles, one contract

The toolkit's mode contract distinguishes **three roles** that touch
the data warehouse, each with a strict capability boundary the toolkit
enforces at every wrapped call site:

```mermaid
flowchart TD
    A["UNICEF data sources<br/>(UIS · SDMX · WB · ILO · ...)"]
    B[("Teams folder<br/>+ Z: drive mirror<br/>(canonical deposit)")]
    C[("data.unicef.org<br/>+ SDMX feed<br/>+ Helix")]

    P["PRODUCER<br/>(Database Manager)<br/><br/>· runs sector pipeline<br/>· pulls live APIs (cached)<br/>· deposits dw_&lt;sector&gt;.&lt;ext&gt;<br/>· writes submission template"]
    R["REVIEWER<br/>(audit / repro)<br/><br/>· re-runs from canonical<br/>· compares to canonical<br/>· files issues<br/>· NEVER calls APIs"]
    I["PUBLISHER (DBP)<br/>(downstream products)<br/><br/>· pulls signed-off deposits<br/>· publishes to data.unicef.org<br/>· feeds SDMX downstream"]

    A -->|fetch + cache| P
    P -->|deposit| B
    B -->|read-only| R
    R -.->|files issue| P
    B -->|publish| I
    I --> C

    style P fill:#1cabe2,color:#fff
    style R fill:#374ea2,color:#fff
    style I fill:#8a8d8f,color:#fff
```

| Role | What they do | Where they write | Network access |
|---|---|---|---|
| **PRODUCER** (DBM) | Runs the sector pipeline, pulls upstream APIs, deposits final `dw_<sector>.<ext>` into the warehouse, writes a submission template. | The canonical deposit (`060.DW-MASTER`). | **Yes** — `dw_apis_allowed = TRUE`. |
| **REVIEWER** (DBR) | Re-runs the sector pipeline from pre-deposited inputs, compares against the canonical deposit, files issues. | A sandbox (`sandboxRoot`). Never touches canonical. | **No** — `dw_apis_allowed = FALSE`. Every API call site raises with a mode-lock message. |
| **PUBLISHER** (DBP) | Pulls signed-off deposits into `data.unicef.org`, SDMX, and downstream products. | Internal infrastructure outside this repo. | N/A. |

The mode is a **session property** read once at profile load time
(`dw_mode` in `~/.config/user_config.yml`). It is not a per-call
argument. See [`docs/mode_contract_integration.md`](docs/mode_contract_integration.md)
for the wiring.

**Co-authored projects: single- or multi-producer.** The mode says what
*a session* does; how many people may *produce* is a property of the
*project*, committed as `cso_project.yml` at the repository root
(`collaboration: single-producer | multi-producer`; no file means
single-producer, the behaviour above). In a multi-producer project, where
co-authors swap the producer and reviewer roles over time, `dw_save()`
refuses to replace an output changed outside `dw_save()` or written by
another user during your session (unless `takeover = TRUE`) and records
the lineage of every write in its sidecar. Switch with
`dw_set_collaboration()` in one reviewed pull request; it baselines the
existing sidecars so the switch is a non-event. Stata applies the same
guards ([#168](https://github.com/unicef-drp/cso-toolkit/issues/168)),
without Python since
[#334](https://github.com/unicef-drp/cso-toolkit/issues/334); the switch
itself is made from R or Python.
See the handbook chapter
[Roles and the mode contract](https://unicef-drp.github.io/cso-toolkit/handbook/chapters/21-roles-and-modes.html#collaboration-model-single--and-multi-producer-projects).

---

## What's inside — by capability

R and Python implement every capability family below; a few functions
are R only. Stata implements the IO contract, the collaboration model
and the reviewer no-API gate, and has no API fetchers and no
aggregation, scaffolding, contract-audit or sync helpers. The
[coverage matrix](book/appendices/a-coverage-matrix.qmd) lists every
function by language. Per-function reference docs are linked in the
right column.

### IO contract — `dw_save`, `dw_use`, `dw_compare`, `dw_merge`, `dw_isid`, `dw_verify_z`, `dw_stage`, `dw_fetch_inputs`, `dw_check_deposit`, `dw_read_provenance`, `dw_provenance_diff`

Uniform file IO with auto-dispatch by extension
(CSV / TSV / XLSX / RDS-or-PKL / DTA / Parquet / JSON / YAML), `isid`
uniqueness check, automatic `.provenance.json` sidecar, Z: drive mirror
on canonical writes, integrity check on canonical reads; for inputs kept
out of Git, fetch-and-verify against the Teams / Z: deposit, and a
run-level comparison of two outputs from their sidecars.

| Function | R | Python | Stata | Reference |
|---|---|---|---|---|
| `dw_save` | ✅ | ✅ | ✅ | [R](docs/dw_io_reference.md) · [Python](docs/dw_io_python_reference.md) |
| `dw_use` | ✅ | ✅ | ✅ | same as above |
| `dw_compare` | ✅ | ✅ | ✅ | same |
| `dw_merge` | ✅ | ✅ | — | R + Python only |
| `dw_isid` | ✅ | ✅ | (embedded in `dw_save`) | same |
| `dw_verify_z` | ✅ | ✅ | — | R + Python only |
| `dw_stage` | ✅ | ✅ | — | Reviewer: copy a canonical input into the sandbox under a hash guard (`.staged.json`); `dw_use(stage = TRUE)` or the `dw_autostage` session key |
| `dw_fetch_inputs` | ✅ | ✅ | ➖ via R/Python (#152) | Fill a gitignored inputs folder from the Teams / Z: deposit ([reference](docs/dw_io_reference.md)) |
| `dw_check_deposit` | ✅ | ✅ | ➖ via R/Python (#152) | Every local input has an identical copy on Teams or Z: |
| `dw_read_provenance` | ✅ | ✅ | ➖ via R/Python (#152) | Read an output's `.provenance.json` sidecar |
| `dw_provenance_diff` | ✅ | ✅ | ➖ via R/Python (#152) | Did this run reproduce the last one? |

`dw_use` accepts **HTTPS URLs** since v0.4.0 — producer downloads
once and freezes the response under `_frozen/<host>/<path>` with a
`.provenance.json` sidecar; reviewer reads only from the frozen
copy. Allowlist is configured per-consumer (empty by default).

### Cached external APIs — `dw_api_fetch`, `dw_api_cached`, `dw_api_inventory`

Mode-aware wrapper around 11 external data sources, the same in R and
Python. Producer hits the live API and caches
under `_apis/<api>/<cache_key>.<ext>`; reviewer reads only from the
cache. Secrets in caller kwargs are redacted before they reach the
provenance sidecar.

| `api =` value | Source | R | Python |
|---|---|---|---|
| `"uis"` | UNESCO UIS REST | ✅ | ✅ |
| `"sdmx"` | Generic SDMX | ✅ | ✅ |
| `"sdmx_codelist"` | UNICEF SDMX codelist | ✅ | ✅ |
| `"wb"`, `"wb_indicators"` | World Bank WDI | ✅ | ✅ |
| `"ilo"` | ILO SDMX | ✅ | ✅ |
| `"unsd_sdg"` | UNSD SDG API | ✅ | ✅ |
| `"github_raw"` | Pinned-commit raw.githubusercontent.com | ✅ | ✅ |
| `"http"`, `"json_get"` | Generic HTTP / JSON | ✅ | ✅ |
| `"csv"` | Flat CSV-at-a-URL (SDMX REST-CSV, Data360, ILOSTAT rplumber) | ✅ | ✅ |

References: [R](docs/dw_api_reference.md) · [Python](docs/dw_api_python_reference.md).

### Aggregation and survey weights — `aggregate_data_v2`, `apply_time_window`, `generate_agg_footnote`, `dw_nestweight`

`aggregate_data_v2()` covers `weighted_mean` / `mean` / `sum` /
`proportion` / `total` (an additive count, for person-count indicators)
with population + country coverage and a coverage
threshold. `apply_time_window()` filters to the latest observation
per country within an inclusive year window. `dw_nestweight()` is a
port of World Bank EduAnalyticsToolkit's
[`edukit_nestweight`](https://github.com/worldbank/EduAnalyticsToolkit)
(Diana Goldemberg) — redistributes survey weights from missing nested
observations so per-stratum totals are preserved (R + Python).

### Project scaffolding — `create_research_project`, `create_official_stats_project`, `create_profile`, `create_sector_script`, `review_profile`

`create_research_project()` and `create_official_stats_project()` (R and
Python, same files) start a new repository with the toolkit's floor in
place: the matching `.gitignore`, `tools/check.R` with its `tools/check`
wrapper and the pre-push hook, a testthat suite, `cso_project.yml` (the
collaboration model, required), the AI-agent files (`AGENTS.md`,
`CLAUDE.md`, `decisions.md`, `.claude/settings.json`), README and CONTRIBUTING skeletons with first-clone steps, the data or
inputs README and manifest, and optionally the vendored helpers
(`vendor = TRUE`), the opt-in workflows (`workflows = TRUE`) and
`git init` with `develop` and the hook path (`git = TRUE`). They never
replace an existing file unless `overwrite = TRUE`. See the handbook
chapter *Starting a repository*.

`create_profile()` scaffolds a `profile_<repo>.R` (or `.py`) with the
standard CSO building blocks: cross-platform user identification, YAML
config load, producer / reviewer `dw_mode` resolution, optional Z:
drive advisory, packages block, sentinel object. `review_profile()`
audits an existing profile for the same building blocks and reports
`pass` / `warn` / `fail` per check. `create_sector_script()` (and the
DW-Production convenience wrapper `create_dw_sector_script()`)
scaffolds a sector run-script template with profile verification,
logging, runtime tracking, and try/catch.

### Contract auditing — `test_scripts`

Recursively scans a directory of `.R` (or `.py`) scripts and flags any
direct call to a raw file-IO or external-API command that the toolkit
wraps (e.g. `read_csv`, `pd.read_csv`, `httr::GET`, `requests.get`,
`rsdmx::readSDMX`, `sdmx.Client`). Per-line escape hatch via
`# cso-allow: <rule-id>`; CI-mode via `error_on_violation = TRUE`
fails the build on any violation.

### Vintage sync — `cso_toolkit_check`, `cso_toolkit_diff`, `cso_toolkit_pull`, `cso_toolkit_sync`, `cso_toolkit_update`

Consumer-side helpers that read the local `.toolkit_manifest.yml`,
query upstream for the latest tag, and warn when the consumer is
behind. `cso_toolkit_sync()` updates in one call: the release notes
since the pin, a per-file diff against the release tag, then the pull
(asking per file) and a re-pinned manifest. `cso_toolkit_update()` does
the whole update of a repository, from a new branch to the commit: it
drops the files the release drops, adds the ones you name, runs the
tests and prints the push and pull-request commands. Reviewer mode
forbids the network call and the update.

### Graceful error envelopes — across every helper

Every `stop()` / `raise` follows a three-part shape so library errors
are grep-friendly and actionable:

```text
[cso_toolkit.dw_save] Reviewer mode forbids writes under canonical: /path
  Reviewer sessions must keep canonical deposits read-only to preserve
  vintage permanence; writes go to the sandbox.
  Fix:
    1. Resolve a sandbox path instead, OR
    2. If this is a deliberate DBM bootstrap, pass `allow_canonical_write = TRUE`.
```

The leading `[cso_toolkit.<func>]` prefix lets you grep a consumer
project for sites that hit a given error class.

---

## Quick start

Same code shape across the three siblings — pick yours.

### R

```r
# 1. Source the vendored helpers (normally done by profile_<repo>.R)
source("00_functions/dw_io.R")
source("00_functions/dw_api.R")

# 2. Set session-level mode + paths
dw_mode <- "producer"
dw_apis_allowed <- TRUE
teamsWrkData <- "/path/to/wrk"
teamsWrkDataCanonical <- teamsWrkData   # producer: the working root is the deposit

# 3. Use the contract
library(dplyr)
df <- tibble::tibble(REF_AREA = c("AGO", "BFA"), OBS_VALUE = c(0.5, 0.7))
dw_save(df, name = "dw_ed_edu.csv", sector = "ed", kind = "wrk",
        isid = "REF_AREA",
        metadata = list(title = "Education indicators", vintage = "2026-05"))
```

### Python

```python
from cso_toolkit import _state, dw_save, dw_use
import pandas as pd

_state.configure(
    teamsWrkData="/path/to/wrk",
    teamsWrkDataCanonical="/path/to/wrk",  # producer: the working root is the deposit
    dw_mode="producer",
    dw_apis_allowed=True,
)

df = pd.DataFrame({"REF_AREA": ["AGO", "BFA"], "OBS_VALUE": [0.5, 0.7]})
dw_save(df, name="dw_ed_edu.csv", sector="ed", kind="wrk",
        isid=["REF_AREA"],
        metadata={"title": "Education indicators", "vintage": "2026-05"})
```

### Stata

```stata
* Wire the mode contract in your profile
global dw_mode "producer"
global teamsWrkDataCanonical "C:/.../013_wrkdata"

* Use the contract
use "input.dta", clear
dw_save, filename("dw_ed_edu.dta")         ///
    path("$teamsWrkDataCanonical/ed")      ///
    idvars(REF_AREA INDICATOR)             ///
    title("Education indicators")          ///
    vintage("2026-05")
```

Per-language full-flavour quick starts live at
[`r/README.md`](r/README.md),
[`python/README.md`](python/README.md),
[`stata/README.md`](stata/README.md).

---

## Install / vendor

Production model is **vendoring** — consumers (DW-Production sector
codebases) copy the helpers into their own `00_functions/` and pin a
version in `.toolkit_manifest.yml`. Why not `source()` /
`pip install` / `net install` over the network:

- **Vintage permanence.** A 2026-05 release re-run must use the helper
  code as it stood in 2026-05. Network sourcing breaks that.
- **AppLocker reality.** UNICEF laptops block many script-installable
  paths; copy-into-`00_functions/` always works.
- **Offline reproducibility.** Reviewers on planes / customs / corporate
  networks need the helpers locally.

For local development, each language also supports a native install
path (`devtools::install_local("r/")`, `pip install -e python/`,
`adopath ++ "stata/src"`). Vendoring stays the production model.

See [`docs/toolkit_strategy.md`](docs/toolkit_strategy.md) for the full
rationale + upgrade flow, and
[`templates/.toolkit_manifest.yml`](templates/.toolkit_manifest.yml)
for the manifest schema.

---

## Versioning and roadmap

Semantic versioning (MAJOR.MINOR.PATCH).

| Tag | Released | Highlights |
|---|---|---|
| `v0.1.0-rc1` | 2026-05-24 | R helpers feature-complete; Stata / Python scaffolded. |
| `v0.2.0` | 2026-05-24 | Stata helpers shipped (`dw_save`, `dw_compare`, `dw_mkdir`); `dw_nestweight` ported from EduAnalyticsToolkit; workflow diagrams. |
| `v0.3.0` | 2026-05-25 | Full Python port (10 modules, 26 public entries); Roxygen-complete R reference (26 Rd files + pkgdown); graceful three-part error envelopes across R + Python; secrets-redaction in `.provenance.json`. |
| `v0.4.0` | 2026-05-26 | DW-Production backports (B1 remote-URL freeze, B2 gzip auto-detect, B3 sidecar `tryCatch`, B4 URLencode + cache-ext fix); testthat regression suite (237 PASS); GitHub Actions CI; tightened producer / reviewer mode contract for `dw_save` + `dw_use` — redundant Teams + Z: producer writes, network-first reviewer reads, `overwrite` default flipped TRUE → FALSE (issue #14, **BREAKING**); remaining Stata helpers — `dw_use`, `dw_require_no_api`, `dw_load_config` (issue #5); R demographics family — `dw_pop()` + `dw_regions()` (issues #17 + #18); `dw_publish()` STUB (issue #15; dry-run only, live submission deferred to v0.5.0). |
| `v0.4.1` | 2026-05-27 | Patch. Restores `dialect = "base"` byte-parity dispatch on `dw_save()` (regression from v0.4.0); fixes Copilot-flagged `dw_use()` regression. Validated against DW-Production NT branch (`tests/test_v041_nt.R`, tests 1–4 PASS). |
| `v0.4.2` | 2026-05-27 | Patch. Fixes a silent-`.tsv` bug in v0.4.1's `dialect = "base"` dispatch — `utils::write.csv()` hardcoded the comma separator, so a `.tsv` write produced CSV content with a `.tsv` extension. `dialect = "base"` now respects the file extension. |
| `v0.4.3` | 2026-05-28 | Integrity release. Two `dw_use()` fixes (issues [#30](https://github.com/unicef-drp/cso-toolkit/issues/30) + [#31](https://github.com/unicef-drp/cso-toolkit/issues/31)) ported from the 2026-05-27 NT reviewer-mode reproducibility audit (DW-Production PR [#133](https://github.com/unicef-drp/DW-Production/pull/133)). `col_select = NULL` conditional dispatch for parquet / dta; new `cols_lenient` flag for `any_of()`-style schema intersect. |
| `v0.4.4` | 2026-05-29 | Quality release. Three milestone issues land in one cycle (PRs [#39](https://github.com/unicef-drp/cso-toolkit/pull/39), [#41](https://github.com/unicef-drp/cso-toolkit/pull/41), [#43](https://github.com/unicef-drp/cso-toolkit/pull/43)). All three surfaced during the v0.4.3.1 fanout audit (IM / WS / HVA install + reviewer-mode runs on 2026-05-28). No public API breaks. |
| `v0.4.5` | 2026-05-29 | Closes v0.4.5 milestone with standalone-source `%>%` binding (issue [#46](https://github.com/unicef-drp/cso-toolkit/issues/46) / PR [#47](https://github.com/unicef-drp/cso-toolkit/pull/47)) and 8 new `dw_`-prefixed aliases (issue [#42](https://github.com/unicef-drp/cso-toolkit/issues/42) / PR [#48](https://github.com/unicef-drp/cso-toolkit/pull/48)). `magrittr` declared as a first-class Import with `importFrom` in NAMESPACE. No public API breaks; both old and new names remain exported throughout v0.4.x. |
| `v0.4.6` | 2026-05-30 | Quality release. Four issues land in one cycle — **HIGH-severity** `dw_is_canonical` recognises OneDrive-mounted Teams Documents path (issue [#54](https://github.com/unicef-drp/cso-toolkit/issues/54); pre-fix, reviewer-mode `dw_save()` could silently overwrite canonical Teams artefacts on UNICEF laptops where Documents is OneDrive-mounted); re-exported `dw_root()` public wrapper around `.dw_root_for()` (issue [#53](https://github.com/unicef-drp/cso-toolkit/issues/53)); `.cso_require("magrittr")` envelope on standalone-source `%>%` gate (issue [#51](https://github.com/unicef-drp/cso-toolkit/issues/51)); `r/.gitattributes` pin so the R subtree checks out with LF endings on Windows (issue [#52](https://github.com/unicef-drp/cso-toolkit/issues/52)). Also lands the cso-toolkit-hosted DW Operations Hub dashboard infrastructure (single-page SPA at `docs/dashboard/`, nightly cron via `.github/workflows/dashboard.yml`) and renames the third role INGESTOR → PUBLISHER (DBM/DBR/DBP). No public API breaks. |
| `v0.5.0` | 2026-06-21 | `dw_use(sheet = NULL)` read-all-sheets; `dwZDrive` recognition in `dw_is_canonical`; `dw_compare` degenerate-side fix; `dw_save` overwrite-confirm. |
| `v0.5.1` | 2026-06-28 | Documentation release — the 20-chapter CSO Toolkit Handbook (Quarto → GitHub Pages) + Citation / Zenodo registration; no helper code changes. |
| `v0.6.0` | 2026-07-01 | `dw_api_fetch(api = "csv")` fetcher for flat CSV-at-a-URL endpoints; fixes the `dw_api_fetch` producer cache write (removed `mirror_to_z`) and adds a `dw_save` atomic-rename retry-with-backoff. |
| `v0.7.0` | 2026-07-12 | Handbook + ecosystem + executed parity: the book becomes **The CSO Handbook** with Part V (microdata archive / datalib) and Part VI (three-tier ecosystem + unicefData); the cross-language **conformance harness** runs R↔Python parity in CI; new `dw_map_drive` (+ `dwZDriveUNC` config key); `dw_load_config` indent-guard + quoted-value fix. No public API breaks. |
| `v0.8.0` | 2026-07-13 | Python parity release: Python exports the canonical `dw_*` aliases (previously they raised `ImportError`; PR [#143](https://github.com/unicef-drp/cso-toolkit/pull/143)), plus `dw_root()` and `dw_default_unicef_allowlist()`; the dashboard workflow deploys from `develop` only (stops the post-release failure on `main`, PR [#142](https://github.com/unicef-drp/cso-toolkit/pull/142)). No public API breaks. |
| `v0.9.0` | 2026-11-19 | Inputs kept out of Git and run comparison (R only; Python / Stata siblings in [#152](https://github.com/unicef-drp/cso-toolkit/issues/152)): `dw_fetch_inputs()` fills a gitignored inputs folder from the Teams / Z: deposit (SHA-256-verified copies, `.gitkeep` per folder, input manifest) and `dw_check_deposit()` proves every input matches it; `dw_read_provenance()` and `dw_provenance_diff()` tell from two sidecars whether a run reproduced the last one ([#153](https://github.com/unicef-drp/cso-toolkit/pull/153), docs [#155](https://github.com/unicef-drp/cso-toolkit/pull/155)). Fixes `dw_toolkit_version()` still reporting `0.6.0`. No public API breaks. |
| `v0.9.1` | 2026-11-19 | Patch ([#159](https://github.com/unicef-drp/cso-toolkit/pull/159), #106 items 2–3): `create_profile(include_z_drive_check = TRUE)` now emits a timeout-bounded Z: probe (`vol`, 3 s) instead of `dir.exists("Z:/")` / `Path.is_dir()`, which could hang on a dead-mapped drive (R + Python); the R, Python and Stata package READMEs use absolute GitHub links so they still resolve when vendored. No public API changes. |
| `v0.10.0` | 2026-11-21 | Update and start repositories (R + Python): `cso_toolkit_sync()` prints the release notes since the pinned tag and updates the vendored copy, with `cso_toolkit_diff()` and `cso_toolkit_pull()` now implemented and reading a release tag ([#181](https://github.com/unicef-drp/cso-toolkit/pull/181)); `create_research_project()` and `create_official_stats_project()` write a new repository's floor ([#172](https://github.com/unicef-drp/cso-toolkit/pull/172)); a single- or multi-producer setting in `cso_project.yml`, with `dw_save()` guards ([#169](https://github.com/unicef-drp/cso-toolkit/pull/169), fixes [#182](https://github.com/unicef-drp/cso-toolkit/pull/182)); repository-hygiene and local-first CI templates ([#167](https://github.com/unicef-drp/cso-toolkit/pull/167)); `cso_toolkit_check()` target-version alert and numeric version comparison ([#163](https://github.com/unicef-drp/cso-toolkit/pull/163), closes #106). Stata: not yet ([#168](https://github.com/unicef-drp/cso-toolkit/issues/168), [#180](https://github.com/unicef-drp/cso-toolkit/issues/180)). MINOR; NEWS lists the changes a consumer may notice. |
| `v0.11.0` | 2026-11-22 | Three languages certified to agree and Stata caught up: `sh tools/certify` records a parity certificate when R, Python and Stata give the same results ([#193](https://github.com/unicef-drp/cso-toolkit/pull/193)); Stata `dw_load_config` reads the user block ([#196](https://github.com/unicef-drp/cso-toolkit/pull/196)) and Stata gains the collaboration model and multi-producer guards ([#198](https://github.com/unicef-drp/cso-toolkit/pull/198)); Python `dw_fetch_inputs()`, `dw_check_deposit()`, `dw_read_provenance()`, `dw_provenance_diff()` ([#201](https://github.com/unicef-drp/cso-toolkit/pull/201)); `dw_compare(diagnose = TRUE)` and `dw_diff_profile()` ([#203](https://github.com/unicef-drp/cso-toolkit/pull/203)); check records for consumer repositories ([#205](https://github.com/unicef-drp/cso-toolkit/pull/205)); AI coding agents: handbook chapter "Working with AI coding agents", a Claude Code plugin, and the agent files in new repositories ([#175](https://github.com/unicef-drp/cso-toolkit/pull/175), [#176](https://github.com/unicef-drp/cso-toolkit/pull/176), [#208](https://github.com/unicef-drp/cso-toolkit/pull/208)); fixes: R doubled CSV quotes ([#199](https://github.com/unicef-drp/cso-toolkit/pull/199)), four Stata bugs, vendored README sync ([#189](https://github.com/unicef-drp/cso-toolkit/pull/189)). MINOR; NEWS lists the changes a consumer may notice. |
| `v0.11.1` | 2026-11-22 | Patch ([#214](https://github.com/unicef-drp/cso-toolkit/pull/214), closes #213): `cso_toolkit_check()` suggests `cso_toolkit_sync()` (release notes first) in its behind-target warning and notices, and drops the manual re-pin step; the template vintage check and handbook chapters 34 and 44 follow. No API change. |
| `v0.12.0` | 2026-11-24 | Python catches up with R: `aggregate_data_v2(method = "total")` ([#221](https://github.com/unicef-drp/cso-toolkit/pull/221)), `dw_api_fetch(api = "csv")` ([#222](https://github.com/unicef-drp/cso-toolkit/pull/222)), `dw_stage()` and `dw_use(stage =)` ([#223](https://github.com/unicef-drp/cso-toolkit/pull/223)); Python finds Z: on a mapped network drive ([#227](https://github.com/unicef-drp/cso-toolkit/pull/227), closes #225); two new parity cases; handbook appendix G explains how the three languages are certified. MINOR: new in Python only. |
| `v0.12.1` | 2026-11-24 | Patch: `create_profile()` output works with scaffolded sector scripts ([#248](https://github.com/unicef-drp/cso-toolkit/pull/248), closes #236); contract-auditor pattern fixes ([#250](https://github.com/unicef-drp/cso-toolkit/pull/250), closes #237); a Python `wb` cache readable by `dw_pop()`, `timeout=` on Python's API fetchers and clearer messages ([#252](https://github.com/unicef-drp/cso-toolkit/pull/252), closes #240); the handbook restructured so each fact has one home, with coverage generated from the code (#234–#247). |
| `v0.13.0` | 2026-12-05 | Same bytes and hashes on every system: `dw_save()` writes CSV, TSV and TXT with LF line endings in R and Python ([#266](https://github.com/unicef-drp/cso-toolkit/pull/266)) and Python's gzipped CSVs hash the same on every save ([#269](https://github.com/unicef-drp/cso-toolkit/pull/269)); hashing a file on Z: no longer warns or slows down in R ([#262](https://github.com/unicef-drp/cso-toolkit/pull/262)); a parity case for file hashes ([#263](https://github.com/unicef-drp/cso-toolkit/pull/263)); the Python suites run in CI on Windows, macOS and Linux ([#264](https://github.com/unicef-drp/cso-toolkit/pull/264)); Stata's suites in the parity certificate and checked version stamps ([#256](https://github.com/unicef-drp/cso-toolkit/pull/256)); `sh tools/check` and a pre-push hook ([#257](https://github.com/unicef-drp/cso-toolkit/pull/257)). MINOR: a CSV re-saved on Windows gets a new `sha256` once. |
| `v0.14.0` | 2026-12-06 | The QA revisit is complete: the three languages' tests line up and its fourteen behaviour decisions are carried out ([#309](https://github.com/unicef-drp/cso-toolkit/pull/309)–[#319](https://github.com/unicef-drp/cso-toolkit/pull/319)); every function has a parity case or a registered gap; `dw_stage()` no longer writes into the canonical deposit ([#226](https://github.com/unicef-drp/cso-toolkit/issues/226)); thirty-six smaller fixes. MINOR: several defaults and outputs change (see NEWS, Migration notes). |
| `v0.15.0` | 2026-12-11 | Stata without Python: `dw_save` and `dw_collaboration` take the hash, the UTC time and the multi-producer guards from six internal `.ado` files ([#351](https://github.com/unicef-drp/cso-toolkit/pull/351)), the hash from the OS hasher, then Stata's own Java, then Mata ([#360](https://github.com/unicef-drp/cso-toolkit/pull/360)), with a field check to run on a user's own computer ([#354](https://github.com/unicef-drp/cso-toolkit/pull/354)); the vendoring manifest carries the Python package as one folder entry, in R and Python ([#348](https://github.com/unicef-drp/cso-toolkit/pull/348)); the dashboard run fails when a data source's token is refused ([#359](https://github.com/unicef-drp/cso-toolkit/pull/359)); one map of country groups for every sector, in R only: `dw_groupings()` reads the Country and Region Metadata release at a pinned commit, and `dw_aggregate_groupings()` (the new name of `dw_regions()`, which stays as a deprecated name) aggregates to every grouping by default ([#362](https://github.com/unicef-drp/cso-toolkit/pull/362)). MINOR: `dw_regions()` is renamed and changes its default (see NEWS, Migration notes). |
| `v1.0.0` | _committed API_ | After the `ed` sector pilot lands and a second sector vendors the helpers without modification. |

**Changelog.** Per-release notes — including breaking-change migration
notes and per-PR provenance — live in [`NEWS.md`](NEWS.md) (the
toolkit follows the R-ecosystem `NEWS.md` convention; there is no
separate `CHANGELOG.md`).

---

## Testing and CI

The toolkit ships a layered test surface; the table says where each
layer runs.

| Layer | What it catches |
|---|---|
| **R `testthat` suite** (`r/tests/testthat/`) | Unit + regression coverage for every helper. `expect_envelope()` asserts the `[cso_toolkit.<func>] WHAT / Why / Fix` shape on every raise. |
| **R `R CMD check`** | Rd syntax, NAMESPACE drift, undefined globals, `\examples{}` blocks. Target: 0 errors / 0 warnings / 0 notes. |
| **Python pytest suite** (`python/tests/`) | Unit and regression tests for the Python port. CI runs them on Windows, macOS and Linux (`.github/workflows/python-tests.yml`). Local: `pytest python/tests`. |
| **Stata suites** (`stata/tests/test_*.do`) | Stata's own behaviour: the `dw_save` contract and guards, `dw_collaboration`, `dw_use`, `dw_compare`, `dw_load_config`, `dw_require_no_api`, `dw_map_drive` and the internal helpers. **Not run in CI** (GitHub's runners have no Stata licence): `sh tools/certify` runs them where Stata is installed and records them in the parity certificate. |
| **Conformance harness** (`conformance/`, `.github/workflows/conformance.yml`) | R and Python round-trip the shared fixture and must agree within 1e-9; runs on push / PR to `main` and `develop`. Stata has no CI job ([#133](https://github.com/unicef-drp/cso-toolkit/issues/133)). |
| **Parity certificate** (`sh tools/certify`, `.github/workflows/parity-certificate.yml`) | The cross-language cases in `conformance/cases/` run in R, Python and Stata locally; `--record` commits `.parity/<hash>.json`; CI verifies a passing certificate on PRs into `main`. |
| **Coverage floors** (`tools/coverage.R`, `tools/coverage_gate.py`) | CI measures how much of the R and Python code the tests run, on Linux, and fails below the floors in `tools/coverage_floors.json` (R 90% of lines, Python 85% of lines and branches). Stata is not measured. |
| **API-surface lock** (`conformance/fixtures/expected/api_surface.json`) | Every public R and Python function and Stata command, with its arguments; a change to the public surface must change the lock in the same pull request. |
| **Python smoke test** (`python/tests/manual/smoke_test.py`) | Round-trip behaviour, provenance sidecar, mode contract, B1–B4 regressions. **Manual-only** — run via `python python/tests/manual/smoke_test.py`. |
| **Python error-envelope test** (`python/tests/manual/error_envelope_test.py`) | Every public raise carries the standard envelope. **Manual-only.** |
| **R manual smoke** (`r/tests/manual/check_consumer_side.R`) | End-to-end vendoring scenario against `api.github.com`. **Manual-only.** |
| **GitHub Actions** (`.github/workflows/r-check.yml`) | Runs `R CMD check` (which invokes the R `testthat` suite) across `ubuntu-latest` (R release + devel), `macos-latest` (release), and `windows-latest` (release) on every push / PR; `.github/workflows/python-tests.yml` runs the Python pytest suite on the same three systems. The Python manual and R-manual layers above are **not run in CI**. |

---

## Repository hygiene and CI for consumer repos

How a repo that vendors the toolkit keeps data out of git and gates its
pull requests (a new repo gets all of it from `create_research_project()`
or `create_official_stats_project()`):

- [`docs/gitignore_guidelines.md`](docs/gitignore_guidelines.md) — data
  never enter git, their `.provenance.json` sidecars always do; templates
  in [`templates/gitignore/`](templates/gitignore/).
- [`docs/ci_cd_guidelines.md`](docs/ci_cd_guidelines.md) — design
  principles and the default check menu, local first: every check runs
  with `sh tools/check` ([`templates/tools/check`](templates/tools/check),
  a wrapper around [`templates/tools/check.R`](templates/tools/check.R));
  `sh tools/check --record` commits a check record
  (`.checks/<content-hash>.json`) that the pre-push hook
  ([`templates/hooks/`](templates/hooks/)) requires by default (set
  `MODE=run` in the hook to run the checks instead); opt-in GitHub
  Actions that call the same script in
  [`templates/workflows/`](templates/workflows/), and a testthat skeleton
  in [`templates/testthat/`](templates/testthat/).

---

## License and citation

Code under [MIT](LICENSE); documentation under CC BY 4.0.

> UNICEF Chief Statistician Office, *cso-toolkit: Shared helpers and
> operating model for child-indicator data warehousing*, v0.15.0 (2026),
> <https://github.com/unicef-drp/cso-toolkit>

---

## See also

- [`r/README.md`](r/README.md) — R package overview (install, layout,
  quick start, error envelope, testing).
- [`python/README.md`](python/README.md) — Python package overview.
- [`stata/README.md`](stata/README.md) — Stata package overview.
- [`docs/roles_and_workflow.md`](docs/roles_and_workflow.md) — full
  PRODUCER / REVIEWER / PUBLISHER role definitions + per-role workflow.
- [`docs/toolkit_strategy.md`](docs/toolkit_strategy.md) — why the
  vendoring model exists.
- [`docs/mode_contract_integration.md`](docs/mode_contract_integration.md)
  — how to wire `dw_mode` into a sector profile.
- [`docs/dw_io_reference.md`](docs/dw_io_reference.md) +
  [`docs/dw_io_python_reference.md`](docs/dw_io_python_reference.md)
  — per-function IO references.
- [`docs/dw_api_reference.md`](docs/dw_api_reference.md) +
  [`docs/dw_api_python_reference.md`](docs/dw_api_python_reference.md)
  — per-function API references.
- [`templates/dbm_submission_template.md`](templates/dbm_submission_template.md)
  — nine-section pre-deposit checklist.
