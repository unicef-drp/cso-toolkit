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
| **R** package `csotoolkit` | [`r/`](r/) | 0.25.2 | R | [r/README.md](r/README.md) | [NEWS.md](NEWS.md) |
| **Python** package `cso_toolkit` | [`python/`](python/) | 0.25.2 | Python 3.9+ | [python/README.md](python/README.md) | [NEWS.md](NEWS.md) |
| **Stata** commands | [`stata/`](stata/) | 0.25.2 | Stata 16+ | [stata/README.md](stata/README.md) | [NEWS.md](NEWS.md) |
| **The CSO Handbook** | [`book/`](book/) | 0.25.2 | — | [online](https://unicef-drp.github.io/cso-toolkit/handbook/) | [NEWS.md](NEWS.md) |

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
  UNSD-SDG, GitHub-raw — with a frozen copy in the deposit and a reviewer-mode
  lockout that physically prevents network calls.
- **Producer / reviewer / publisher** is a session-level mode, not a
  per-call argument; the contract is enforced at every wrapped call site, not
  by convention.
- Same behaviour across **R**, **Python**, and **Stata**; vendored
  into consumer repos via a 1-line manifest pin, not installed over
  the network.
- Works alongside two **UNICEF-supported packages** that serve
  provenance and dissemination: **unicefData** (UNICEF's published
  indicators) and **datalib** (the survey-microdata archive). Other
  agencies' APIs remain a main input.

---

## Table of contents

- [Motivation](#motivation)
- [Architecture at a glance](#architecture-at-a-glance)
  (with [the wider ecosystem](#the-wider-ecosystem-inputs-provenance-and-dissemination):
  unicefData and datalib)
- [Three roles, one contract](#three-roles-one-contract)
- [What's inside — by capability](#whats-inside--by-capability)
- [Quick start](#quick-start)
- [Install / vendor](#install--vendor)
- [Versioning and roadmap](#versioning-and-roadmap)
- [Testing and CI](#testing-and-ci)
- [Repository hygiene and CI for consumer repos](#repository-hygiene-and-ci-for-consumer-repos)
- [Quality control](#quality-control)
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
   checks, and the mode contract — so any analytics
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

<p align="center">
  <img src="book/images/readme-architecture.svg" width="100%"
       alt="Other agencies' APIs feed the toolkit in producer mode. datalib supplies survey microdata to both kinds of analysis repository, which run the toolkit's contract: the pipelines that turn microdata into country indicators for the warehouse, and analytical pipelines such as research projects and other analysis. The toolkit encodes one contract in five capability families, implemented in R, Python and Stata and checked by tests, the parity certificate, coverage floors and the API lock; the CSO Handbook documents it. Both kinds of repository vendor the helpers. Warehouse pipelines deposit their outputs in the canonical deposit, which reviewers read frozen. Signed-off deposits are published as UNICEF indicators, which unicefData reads as an input to analytical pipelines. datalib and unicefData are UNICEF-supported packages that serve provenance and dissemination.">
</p>

Three layered ideas:

- **The toolkit** (this repo) encodes the contract once. It groups its
  helpers into five capability families: **IO**, **external API**,
  **vintage sync**, **aggregation**, and **scaffolding / audit**.
- **Three language siblings** (R, Python, Stata) implement the same
  contract in idiomatic form for each language. Same function names,
  same `.provenance.json` schema, same mode-aware path routing, same
  error-envelope shape (`[cso_toolkit.<func>] WHAT / Why / Fix`).
- **Consumer repos** are of two kinds: the pipelines that build the
  indicator warehouse (DW-Production sector pipelines, CCRI / geospatial)
  and analytical pipelines (research projects, papers, briefs). Both
  vendor the helpers into their own `00_functions/`. In a warehouse
  pipeline the producer
  deposits artefacts into the canonical Teams / Z: store; reviewers
  re-run against the frozen deposit without ever calling out.

### The wider ecosystem: inputs, provenance and dissemination

The toolkit is one of three tiers of code around a CSO pipeline. The
tier says who maintains the code and what the handbook asserts about it
([Part VI](https://unicef-drp.github.io/cso-toolkit/handbook/chapters/61-ecosystem.html)
of the handbook gives the full rules).

| Tier | What it is | Members |
|---|---|---|
| **(i) The toolkit** | This repository: the `dw_*` contract in R, Python and Stata | The functions listed under [What's inside](#whats-inside--by-capability) |
| **(ii) UNICEF-supported packages** | Full packages with their own repositories, releases and changelogs, maintained by CSO staff | [unicefData](https://github.com/unicef-drp/unicefData) (full member); [datalib](https://github.com/unicef-drp/datalib-unicef) (provisional member: public since July 2026, membership decision open) |
| **(iii) Curated third-party functions** | External packages used in production pipelines, each recorded as having behaved as described on a stated date | The handbook's curated third-party appendix |

The two tier-(ii) packages serve **provenance** (where a number comes
from) and **dissemination** (how it reaches its users), one for each
data layer:

- **unicefData** reads UNICEF's published indicators, the figures on
  [data.unicef.org](https://data.unicef.org), as a tidy table in R,
  Python and Stata. For provenance, it gives the released figure that a
  pipeline's aggregate can be checked against; for dissemination, it is
  how analysts and the public get those figures, and an input to
  analytical pipelines. See the handbook
  chapter
  [unicefData](https://unicef-drp.github.io/cso-toolkit/handbook/chapters/62-unicefdata.html).
- **datalib** is the tool of the survey-microdata archive: it finds,
  loads and merges household and person records shelved under one
  folder convention (the IHSN grammar), in R, Python and Stata. For
  provenance, the untouched source is kept next to every derived file,
  so an estimate can be traced to the records it rests on; for
  dissemination, it is how those records are shared under the archive's
  governance. It is an input to both kinds of pipeline, which run the toolkit's
  contract: the sector pipelines that turn microdata into country
  indicators for the warehouse, and analytical pipelines such as research
  projects and other analysis. See
  [Part V](https://unicef-drp.github.io/cso-toolkit/handbook/chapters/51-microdata-archive.html)
  of the handbook. The indicators computed from microdata enter the
  warehouse; the microdata themselves never enter the indicator deposit,
  and indicator deposits never enter the microdata archive.

**Other agencies' APIs remain a main input.** UIS, the World Bank,
ILO, UNSD-SDG and any SDMX source are read through the toolkit's
`dw_api_fetch()`, so a producer's fetch is frozen in the deposit and a
reviewer replays it without the network (see
[Frozen API fetches](#frozen-api-fetches--other-agencies-data-as-input)).

The toolkit does not depend on either package: each has its own
release line, and a pipeline uses them side by side.

---

## Three roles, one contract

The toolkit's mode contract distinguishes **three roles** that touch
the data warehouse, each with a strict capability boundary the toolkit
enforces at every wrapped call site:

<p align="center">
  <img src="book/images/readme-roles.svg" width="100%"
       alt="The producer fetches from partner agencies' data warehouses (network calls, producer mode only), reads the microdata archive through datalib, and deposits outputs in the canonical deposit. The reviewer reads the deposit read-only, with no network access, and files issues back to the producer. The publisher takes signed-off deposits to data.unicef.org and the SDMX feed.">
</p>

| Role | What they do | Where they write | Network access |
|---|---|---|---|
| **PRODUCER** (DBM) | Runs the sector pipeline, pulls partner agencies' APIs, reads the microdata archive through datalib, deposits final `dw_<sector>.<ext>` into the warehouse, writes a submission template. | The canonical deposit (`060.DW-MASTER`). | **Yes** — `dw_apis_allowed = TRUE`. |
| **REVIEWER** (DBR) | Re-runs the sector pipeline from pre-deposited inputs, compares against the canonical deposit, files issues. | A sandbox (`sandboxRoot`). Never touches canonical. | **No** — `dw_apis_allowed = FALSE`. Every API call site raises with a mode-lock message. |
| **PUBLISHER** (DBP) | Pulls signed-off deposits into `data.unicef.org`, SDMX, and downstream products. | No data. `dw_publish()` checks the deposit and Z:, and keeps its record and report in the project; sending the file is still done outside the toolkit. | **No** — `dw_apis_allowed = FALSE`. |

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
[#334](https://github.com/unicef-drp/cso-toolkit/issues/334), and its
`dw_set_collaboration` makes the switch too.
See the handbook chapter
[Roles and the mode contract](https://unicef-drp.github.io/cso-toolkit/handbook/chapters/21-roles-and-modes.html#collaboration-model-single--and-multi-producer-projects).

---

## What's inside — by capability

Every public function, by family, with the languages that have it. R
and Python have every function except Stata's `dw_load_config`, the
run functions `dw_run`, `dw_run_indicators` and `dw_run_scope`, which
are in R and Stata, and the run-record helpers `dw_log_output` and
`dw_log_compare` and the indicator register's `dw_indicator_register`
and `dw_indicator_register_seed`, which are in R only for now. Stata
has the IO contract, the path, session and collaboration helpers, the
reviewer no-API gate, the aggregation helpers, the API fetchers, the
vendoring commands, the profile writer and reviewer, the data report,
the contract auditor and the project and sector-script scaffolders. In
the tables, ✅ means the language has the function, "R/Py"
that Stata routes the step through R or Python, and — that the
language has no counterpart, with the reason in the
[coverage matrix](book/appendices/a-coverage-matrix.qmd).

### IO contract — reading, writing and comparing files

Uniform file IO with auto-dispatch by extension
(CSV / TSV / XLSX / RDS-or-PKL / DTA / Parquet / JSON / YAML), `isid`
uniqueness check, automatic `.provenance.json` sidecar, Z: drive mirror
on canonical writes, integrity check on canonical reads; for inputs kept
out of Git, fetch-and-verify against the Teams / Z: deposit, and a
run-level comparison of two outputs from their sidecars.

| Function | What it does | R | Python | Stata |
|---|---|---|---|---|
| `dw_save` | Write a file by its extension, with a `.provenance.json` sidecar, a uniqueness check and the Z: mirror | ✅ | ✅ | ✅ |
| `dw_use` | Read a file by its extension; integrity check on canonical reads | ✅ | ✅ | ✅ |
| `dw_compare` | Compare a dataset with a reference: rows added, removed and changed | ✅ | ✅ | ✅ |
| `dw_profile_diff` | Where a `dw_compare()` mismatch comes from, column by column | ✅ | ✅ | ✅ (also `dw_compare, diagnose`) |
| `dw_log_output` | Log a file a step wrote, and record it for the run's verdict | ✅ | — | — |
| `dw_log_compare` | Compare that file with its canonical deposit, log the counts, and record them for the run's verdict | ✅ | — | — |
| `dw_indicator_register` | Read and check the indicator register (each sector's master and deep dives), and rebuild its generated tables | ✅ | — | — |
| `dw_indicator_register_seed` | Write a sector's deep dives from a reference (RDM by default): the fields the register compares with it, copied as they are | ✅ | — | — |
| `dw_merge` | Merge with a declared cardinality (`m:1`, `1:1`, `1:m`, `m:m`), checked against the data | ✅ | ✅ | ✅ |
| `dw_isid` | Check that a key identifies the rows uniquely | ✅ | ✅ | ✅ |
| `dw_verify_z` | Check a canonical Teams file against its Z: mirror | ✅ | ✅ | ✅ |
| `dw_replace_z` | Reviewer: replace an old copy on Z: with the deposit's file and record, for one file; the old copy is kept | ✅ | ✅ | ✅ |
| `dw_stage` | Reviewer: copy a canonical input into the sandbox under a hash guard (`.staged.json`); also `dw_use(stage = TRUE)` or the `dw_autostage` session key | ✅ | ✅ | ✅ |
| `dw_fetch_inputs` | Fill a gitignored inputs folder from the Teams / Z: deposit, SHA-256-verified | ✅ | ✅ | ✅ |
| `dw_check_deposit` | Check that every local input has an identical copy on Teams or Z: | ✅ | ✅ | ✅ |
| `dw_download_raw` | Download a file a source publishes into the raw data folder: checked before it is saved, never replaced by a different file unless asked, a replaced file kept, every download recorded | ✅ | ✅ | ✅ |
| `dw_download_files` | The same for a list of files, with a manifest of the download (`download.json`) beside the records of the runs | ✅ | ✅ | ✅ |
| `dw_unzip` | Extract a zip of the raw data folder into a folder beside it, with a record of each file and a list of all; says when the files are of an earlier zip | ✅ | ✅ | ✅ |
| `dw_sync_places` | In a project that keeps its data in the repository first: bring the repository, Teams and Z: in step, for a file or a folder | ✅ | ✅ | ✅ |
| `dw_commit_manifests` | Commit the records of the data files, and nothing else | ✅ | ✅ | ✅ |
| `dw_provenance_read` | Read an output's `.provenance.json` sidecar | ✅ | ✅ | ✅ |
| `dw_provenance_diff` | Compare two runs' sidecars: did this run reproduce the last one? | ✅ | ✅ | ✅ |

`dw_use` accepts **HTTPS URLs** since v0.4.0 — producer downloads
once and freezes the response under `_frozen/<host>/<path>` with a
`.provenance.json` sidecar; reviewer reads only from the frozen
copy. Allowlist is configured per-consumer (empty by default).
References: [R](docs/dw_io_reference.md) · [Python](docs/dw_io_python_reference.md).

### Running the pipeline — one function for every level

`dw_run()` runs any part of a repository's pipeline from its run plan
(`run_plan.yml`): the whole of it, one sector, one domain, some
indicators or one indicator, the same way at each level, in RStudio or
unattended. It logs and compares the outputs the plan names and gives a
verdict per sector or domain and for the run. It is new: DW-Production
adopted it in December 2026, after a pilot (#462). Stata has its own `dw_run`, which reads
the same plan and runs do-files; `help dw_run` lists what differs from R.
The template plan is
[`templates/metadata/run_plan.yml`](templates/metadata/run_plan.yml); the
handbook chapter is
[Running the pipeline with `dw_run()`](book/chapters/running-the-pipeline.qmd).

| Function | What it does | R | Python | Stata |
|---|---|---|---|---|
| `dw_run` | Run, read (`action = "load"`) or list (`action = "plan"`) any part of the pipeline from the run plan, with a verdict per node and for the run. Stata runs do-files, R runs R scripts | ✅ | — | ✅ |
| `dw_run_indicators` | Inside a step: the indicator codes the run asks for, or `NULL` (Stata: an empty `r(indicators)`) for every code | ✅ | — | ✅ |
| `dw_run_scope` | Inside a step: the run's sector, domains and indicators; outside a run, the `DW_SCOPE_*` variables, for sector conductors | ✅ | — | ✅ |

### Paths, session and collaboration

Where files go, what the session prints, and who may produce in a
project (see [Three roles, one contract](#three-roles-one-contract)).

| Function | What it does | R | Python | Stata |
|---|---|---|---|---|
| `dw_root` | The mode-aware repository or canonical root for a kind of file | ✅ | ✅ | ✅ |
| `dw_resolve_path` | Resolve a logical DW path to a file path | ✅ | ✅ | ✅ |
| `dw_is_canonical` | Whether a path lies under a canonical deposit root | ✅ | ✅ | ✅ |
| `dw_mkdir` | Create nested folders under an existing parent | ✅ | ✅ | ✅ |
| `dw_map_drive` | Map the team network drive from the user config (Windows) | ✅ | ✅ | ✅ |
| `dw_warnings` | The session's warnings that carry a code, as a table a program can read | ✅ | ✅ | ✅ |
| `dw_verbosity` | Set how much the toolkit prints in this session | ✅ | ✅ | ✅ |
| `dw_toolkit_version` | The toolkit version the vendored copy came from | ✅ | ✅ | ✅ |
| `dw_default_unicef_allowlist` | The standard UNICEF-owned URLs that `dw_use()` may freeze | ✅ | ✅ | ✅ |
| `dw_collaboration` | Read the project's collaboration model from `cso_project.yml` | ✅ | ✅ | ✅ |
| `dw_current_user` | The name recorded for you in every file: `dw_user_id`, or your login | ✅ | ✅ | ✅ |
| `dw_set_collaboration` | Switch between single- and multi-producer, in one reviewed pull request | ✅ | ✅ | ✅ |

### Frozen API fetches — other agencies' data as input

Other agencies' APIs are a main input to the warehouse. A mode-aware
wrapper covers 10 external data sources, the same in R and Python.
A producer calls the live API and freezes the answer under `_apis/<api>/<fetch_key>.<ext>`;
a reviewer reads only the frozen copy. Secrets in caller kwargs are
redacted before they reach the provenance sidecar. Stata reads any
source's frozen table (`dw_api_fetch`, `dw_use_fetch`, `dw_api_inventory`,
and `dw_pop` for the World Bank's population) and fetches the `csv` and `github_raw`
sources itself, and the UN's population with `dw_pop`; the others are fetched with
R or Python.

| Function | What it does | R | Python | Stata |
|---|---|---|---|---|
| `dw_api_fetch` | Fetch from one of the sources below: a producer's first call fetches and freezes, every later call and every reviewer reads the frozen copy; an overwrite keeps the copy it replaces | ✅ | ✅ | ✅ (fetches `csv`, `github_raw`) |
| `dw_use_fetch` | Read a saved fetch, for a script that only uses it: it never calls the API, and stops when there is no copy | ✅ | ✅ | ✅ |
| `dw_api_inventory` | List every frozen fetch under the canonical root | ✅ | ✅ | ✅ |
| `dw_require_no_api` | Stop before a live API call unless this is a producer's session | ✅ | ✅ | ✅ |
| `dw_publish` | Check a deposited file before it is published: in publisher mode, that the deposit and Z: hold the same file and record. Submission to the Helix data platform is still to come ([#15](https://github.com/unicef-drp/cso-toolkit/issues/15)) | ✅ | ✅ | ✅ |

| `api =` value | Source | R | Python |
|---|---|---|---|
| `"uis"` | UNESCO UIS REST | ✅ | ✅ |
| `"sdmx"` | Generic SDMX | ✅ | ✅ |
| `"sdmx_codelist"` | UNICEF SDMX codelist | ✅ | ✅ |
| `"wb"` | World Bank WDI | ✅ | ✅ |
| `"ilo"` | ILO SDMX | ✅ | ✅ |
| `"unsd_sdg"` | UNSD SDG API | ✅ | ✅ |
| `"github_raw"` | Pinned-commit raw.githubusercontent.com | ✅ | ✅ |
| `"http"`, `"json_get"` | Generic HTTP / JSON | ✅ | ✅ |
| `"csv"` | Flat CSV-at-a-URL (SDMX REST-CSV, Data360, ILOSTAT rplumber) | ✅ | ✅ |

References: [R](docs/dw_api_reference.md) · [Python](docs/dw_api_python_reference.md).

### Aggregation, survey weights and country groups

From country rows to regional and global aggregates, with the
population weights, the coverage rules and the footnote that goes with
each aggregate.

| Function | What it does | R | Python | Stata |
|---|---|---|---|---|
| `dw_aggregate_data_v2` | Aggregate by `weighted_mean`, `mean`, `sum`, `proportion` or `total` (an additive count), with population and country coverage and a coverage threshold | ✅ | ✅ | ✅ |
| `dw_aggregate_data` | The first version: aggregate with optional weights and a global total | ✅ | ✅ | ✅ |
| `dw_apply_time_window` | Keep each country's latest observation within an inclusive year window, with exemptions | ✅ | ✅ | ✅ |
| `dw_generate_agg_footnote` | The standard footnote for an aggregate | ✅ | ✅ | ✅ |
| `dw_nestweight` | Redistribute survey weights from missing nested observations, so per-stratum totals are preserved | ✅ | ✅ | ✅ |
| `dw_pop` | The population of each country, by age and sex, as an estimate or a projection: the UN's by default, or the World Bank's | ✅ | ✅ | ✅ (reads the World Bank's from the frozen copy) |
| `dw_groupings` | The country groups of the Country and Region Metadata release, at a pinned commit | ✅ | ✅ | ✅ (reads the frozen file) |
| `dw_aggregate_groupings` | Aggregate to every grouping, or the ones named (formerly `dw_regions()`) | ✅ | ✅ | ✅ |

`dw_nestweight()` is a port of World Bank EduAnalyticsToolkit's
[`edukit_nestweight`](https://github.com/worldbank/EduAnalyticsToolkit)
(Diana Goldemberg). In Stata the aggregation commands replace the data
in memory, as `collapse` does.

### Project scaffolding and reports

| Function | What it does | R | Python | Stata |
|---|---|---|---|---|
| `create_research_project` | Start a research repository (paper, analysis, replication package) with the toolkit's floor in place | ✅ | ✅ | ✅ (templates from a clone) |
| `create_official_stats_project` | Start an official-statistics repository (production pipeline) the same way | ✅ | ✅ | ✅ (templates from a clone) |
| `dw_profile_create` | Write a `profile_<repo>.R` (`.py`, `.do`) with the standard building blocks | ✅ | ✅ | ✅ |
| `dw_profile_review` | Audit an existing profile for those blocks: `pass` / `warn` / `fail` per check | ✅ | ✅ | ✅ |
| `dw_create_sector_script` | Write a sector run-script template | ✅ | ✅ | ✅ (a `.do` file) |
| `create_dw_sector_script` | The same, with DW-Production's conventions | ✅ | ✅ | ✅ (a `.do` file) |
| `dw_generate_markdown_report` | A descriptive-statistics Markdown report for one CSV file | ✅ | ✅ | ✅ |
| `dw_process_all_csv_files` | The same report for every CSV in a folder | ✅ | ✅ | ✅ |
| `dw_load_config` | Stata: read the user config (`~/.config/user_config.yml`); in R and Python the generated profile does this | — | — | ✅ |

`create_research_project()` and `create_official_stats_project()` (R,
Python and Stata, same files) start a new repository with the toolkit's floor in
place: the matching `.gitignore`, `tools/check.R` with its `tools/check`
wrapper and the pre-push hook, a testthat suite, `cso_project.yml` (the
collaboration model, required), the AI-agent files (`AGENTS.md`,
`CLAUDE.md`, `decisions.md`, `.claude/settings.json`), README and CONTRIBUTING skeletons with first-clone steps, the data or
inputs README and manifest, and optionally the vendored helpers
(`vendor = TRUE`), the opt-in workflows (`workflows = TRUE`) and
`git init` with `develop` and the hook path (`git = TRUE`). They never
replace an existing file unless `overwrite = TRUE`. See the handbook
chapter *Starting a repository*. In Stata the options are
`collaboration()`, `members()`, `vendor`, `workflows`, `git` and
`overwrite`, and the templates come from a cso-toolkit clone (the one whose `stata/src`
is on the adopath, else `toolkitsource()` or `CSO_TOOLKIT_ROOT`), as
`net install` does not carry them.

`dw_profile_create()` scaffolds a `profile_<repo>.R` (or `.py`) with the
standard CSO building blocks: cross-platform user identification, YAML
config load, `dw_mode` resolution (three modes), optional Z:
drive advisory, packages block, sentinel object. The sector-script
templates add profile verification, logging, runtime tracking, and
try/catch. Each language writes its own: `00_run_<code>.R`, `.py`, or in
Stata a `.do` file with a `capture noisily` block. In Stata,
`dw_profile_create` writes `profile_<repo>.do`, which reads the user
config through `dw_load_config`, and `dw_profile_review` returns its ten
verdicts in `r()`.

### Contract auditing

| Function | What it does | R | Python | Stata |
|---|---|---|---|---|
| `dw_test_scripts` | Flag direct calls to the raw file-IO and API commands the toolkit wraps | ✅ (`.R` scripts) | ✅ (`.py` scripts) | ✅ (`.do` / `.ado` scripts) |

`dw_test_scripts()` scans a directory recursively and flags any direct
call to a command the toolkit wraps (e.g. `read_csv`, `pd.read_csv`,
`httr::GET`, `requests.get`, `rsdmx::readSDMX`, `sdmx.Client`). Per-line
escape hatch via `# cso-allow: <rule-id>`; CI-mode via
`error_on_violation = TRUE` fails the build on any violation. The Stata
command scans `.do` and `.ado` files for `use`, `save`,
`import delimited`, `export delimited`, Excel, `yaml read`/`write`,
`copy` from a URL, `sdmxuse`, `wbopendata` and shell downloads; the
escape hatch is a `// cso-allow: <rule-id>` comment and CI-mode is
`erroronviolation`.

### Vintage sync

Consumer-side helpers for the vendored copy. Reviewer mode forbids the
network call and the update. The Stata commands manage the same vendored
R and Python helpers and the same manifest, read the release from a local
clone (`toolkitsource()`), and never ask: `noconfirm` writes, and without
it a pull that would write stops. A Stata `.ado` copy is still updated by
hand (see the handbook chapter *Vendoring and updates*).

| Function | What it does | R | Python | Stata |
|---|---|---|---|---|
| `cso_toolkit_check` | Warn when the vendored copy is behind a target or the latest tag | ✅ | ✅ | ✅ |
| `cso_toolkit_diff` | Per-file differences between the vendored copy and a release | ✅ | ✅ | ✅ |
| `cso_toolkit_pull` | Refresh the vendored files to a release, asking per file | ✅ | ✅ | ✅ (never asks) |
| `cso_toolkit_sync` | All three in one call: the release notes since the pin, the diff, the pull and a re-pinned manifest | ✅ | ✅ | ✅ |
| `cso_toolkit_update` | The whole update of a repository, from a new branch to the commit: drops the files the release drops, adds the ones you name, runs the tests and prints the push and pull-request commands | ✅ | ✅ | ✅ |

### Graceful error envelopes — across every helper

Every `stop()` / `raise` follows a three-part shape so library errors
are grep-friendly and actionable:

```text
[cso_toolkit.dw_save] WRITE_NOT_ALLOWED: Reviewer mode forbids writes to canonical (Teams) deposit: /path
 Reviewer sessions must keep canonical / Z: deposits read-only to preserve
 vintage permanence; writes go to the local repo sandbox.
 Fix:
 1. Resolve a sandbox path instead (the profile's `teamsWrkData` should
    point there in reviewer mode), OR
 2. If this is a deliberate Database Manager bootstrap, pass
    `allow_canonical_write = TRUE`.
```

The leading `[cso_toolkit.<func>]` prefix lets you grep a consumer
project for sites that hit a given error class.

---

## Quick start

Same code shape across the three siblings — pick yours.

### R

```r
# 1. Source the vendored helpers (normally done by profile_<repo>.R)
source("00_functions/R/dw_io.R")
source("00_functions/R/dw_api.R")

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
codebases) copy the helpers into their own `00_functions/`, one folder per language,
and pin a version in each folder's `.toolkit_manifest.yml`. Why not `source()` /
`pip install` / `net install` over the network:

- **Vintage permanence.** A 2026-05 release re-run must use the helper
  code as it stood in 2026-05. Network sourcing breaks that.
- **AppLocker reality.** UNICEF laptops block many script-installable
  paths; copy-into-`00_functions/` always works.
- **Offline reproducibility.** Reviewers on planes / customs / corporate
  networks need the helpers locally.

For local development, each language also supports a native install
path (`devtools::install_local("r/")`, `pip install -e python/`,
`adopath ++ "stata/src"`, or `stata/install_cso_toolkit.do`, which runs
`net install`; see [`stata/README.md`](stata/README.md)).
Vendoring stays the production model.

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
| `v0.9.0` | 2026-11-19 | Inputs kept out of Git and run comparison (R only; Python / Stata siblings in [#152](https://github.com/unicef-drp/cso-toolkit/issues/152)): `dw_fetch_inputs()` fills a gitignored inputs folder from the Teams / Z: deposit (SHA-256-verified copies, `.gitkeep` per folder, input manifest) and `dw_check_deposit()` proves every input matches it; `dw_provenance_read()` and `dw_provenance_diff()` tell from two sidecars whether a run reproduced the last one ([#153](https://github.com/unicef-drp/cso-toolkit/pull/153), docs [#155](https://github.com/unicef-drp/cso-toolkit/pull/155)). Fixes `dw_toolkit_version()` still reporting `0.6.0`. No public API breaks. |
| `v0.9.1` | 2026-11-19 | Patch ([#159](https://github.com/unicef-drp/cso-toolkit/pull/159), #106 items 2–3): `dw_profile_create(include_z_drive_check = TRUE)` now emits a timeout-bounded Z: probe (`vol`, 3 s) instead of `dir.exists("Z:/")` / `Path.is_dir()`, which could hang on a dead-mapped drive (R + Python); the R, Python and Stata package READMEs use absolute GitHub links so they still resolve when vendored. No public API changes. |
| `v0.10.0` | 2026-11-21 | Update and start repositories (R + Python): `cso_toolkit_sync()` prints the release notes since the pinned tag and updates the vendored copy, with `cso_toolkit_diff()` and `cso_toolkit_pull()` now implemented and reading a release tag ([#181](https://github.com/unicef-drp/cso-toolkit/pull/181)); `create_research_project()` and `create_official_stats_project()` write a new repository's floor ([#172](https://github.com/unicef-drp/cso-toolkit/pull/172)); a single- or multi-producer setting in `cso_project.yml`, with `dw_save()` guards ([#169](https://github.com/unicef-drp/cso-toolkit/pull/169), fixes [#182](https://github.com/unicef-drp/cso-toolkit/pull/182)); repository-hygiene and local-first CI templates ([#167](https://github.com/unicef-drp/cso-toolkit/pull/167)); `cso_toolkit_check()` target-version alert and numeric version comparison ([#163](https://github.com/unicef-drp/cso-toolkit/pull/163), closes #106). Stata: not yet ([#168](https://github.com/unicef-drp/cso-toolkit/issues/168), [#180](https://github.com/unicef-drp/cso-toolkit/issues/180)). MINOR; NEWS lists the changes a consumer may notice. |
| `v0.11.0` | 2026-11-22 | Three languages certified to agree and Stata caught up: `sh tools/certify` records a parity certificate when R, Python and Stata give the same results ([#193](https://github.com/unicef-drp/cso-toolkit/pull/193)); Stata `dw_load_config` reads the user block ([#196](https://github.com/unicef-drp/cso-toolkit/pull/196)) and Stata gains the collaboration model and multi-producer guards ([#198](https://github.com/unicef-drp/cso-toolkit/pull/198)); Python `dw_fetch_inputs()`, `dw_check_deposit()`, `dw_provenance_read()`, `dw_provenance_diff()` ([#201](https://github.com/unicef-drp/cso-toolkit/pull/201)); `dw_compare(diagnose = TRUE)` and `dw_profile_diff()` ([#203](https://github.com/unicef-drp/cso-toolkit/pull/203)); check records for consumer repositories ([#205](https://github.com/unicef-drp/cso-toolkit/pull/205)); AI coding agents: handbook chapter "Working with AI coding agents", a Claude Code plugin, and the agent files in new repositories ([#175](https://github.com/unicef-drp/cso-toolkit/pull/175), [#176](https://github.com/unicef-drp/cso-toolkit/pull/176), [#208](https://github.com/unicef-drp/cso-toolkit/pull/208)); fixes: R doubled CSV quotes ([#199](https://github.com/unicef-drp/cso-toolkit/pull/199)), four Stata bugs, vendored README sync ([#189](https://github.com/unicef-drp/cso-toolkit/pull/189)). MINOR; NEWS lists the changes a consumer may notice. |
| `v0.11.1` | 2026-11-22 | Patch ([#214](https://github.com/unicef-drp/cso-toolkit/pull/214), closes #213): `cso_toolkit_check()` suggests `cso_toolkit_sync()` (release notes first) in its behind-target warning and notices, and drops the manual re-pin step; the template vintage check and handbook chapters 34 and 44 follow. No API change. |
| `v0.12.0` | 2026-11-24 | Python catches up with R: `dw_aggregate_data_v2(method = "total")` ([#221](https://github.com/unicef-drp/cso-toolkit/pull/221)), `dw_api_fetch(api = "csv")` ([#222](https://github.com/unicef-drp/cso-toolkit/pull/222)), `dw_stage()` and `dw_use(stage =)` ([#223](https://github.com/unicef-drp/cso-toolkit/pull/223)); Python finds Z: on a mapped network drive ([#227](https://github.com/unicef-drp/cso-toolkit/pull/227), closes #225); two new parity cases; handbook appendix G explains how the three languages are certified. MINOR: new in Python only. |
| `v0.12.1` | 2026-11-24 | Patch: `dw_profile_create()` output works with scaffolded sector scripts ([#248](https://github.com/unicef-drp/cso-toolkit/pull/248), closes #236); contract-auditor pattern fixes ([#250](https://github.com/unicef-drp/cso-toolkit/pull/250), closes #237); a Python `wb` cache readable by `dw_pop()`, `timeout=` on Python's API fetchers and clearer messages ([#252](https://github.com/unicef-drp/cso-toolkit/pull/252), closes #240); the handbook restructured so each fact has one home, with coverage generated from the code (#234–#247). |
| `v0.13.0` | 2026-12-05 | Same bytes and hashes on every system: `dw_save()` writes CSV, TSV and TXT with LF line endings in R and Python ([#266](https://github.com/unicef-drp/cso-toolkit/pull/266)) and Python's gzipped CSVs hash the same on every save ([#269](https://github.com/unicef-drp/cso-toolkit/pull/269)); hashing a file on Z: no longer warns or slows down in R ([#262](https://github.com/unicef-drp/cso-toolkit/pull/262)); a parity case for file hashes ([#263](https://github.com/unicef-drp/cso-toolkit/pull/263)); the Python suites run in CI on Windows, macOS and Linux ([#264](https://github.com/unicef-drp/cso-toolkit/pull/264)); Stata's suites in the parity certificate and checked version stamps ([#256](https://github.com/unicef-drp/cso-toolkit/pull/256)); `sh tools/check` and a pre-push hook ([#257](https://github.com/unicef-drp/cso-toolkit/pull/257)). MINOR: a CSV re-saved on Windows gets a new `sha256` once. |
| `v0.14.0` | 2026-12-06 | The QA revisit is complete: the three languages' tests line up and its fourteen behaviour decisions are carried out ([#309](https://github.com/unicef-drp/cso-toolkit/pull/309)–[#319](https://github.com/unicef-drp/cso-toolkit/pull/319)); every function has a parity case or a registered gap; `dw_stage()` no longer writes into the canonical deposit ([#226](https://github.com/unicef-drp/cso-toolkit/issues/226)); thirty-six smaller fixes. MINOR: several defaults and outputs change (see NEWS, Migration notes). |
| `v0.15.0` | 2026-12-11 | Stata without Python: `dw_save` and `dw_collaboration` take the hash, the UTC time and the multi-producer guards from seven internal `.ado` files ([#351](https://github.com/unicef-drp/cso-toolkit/pull/351)), the hash from the OS hasher, then Stata's own Java, then Mata ([#360](https://github.com/unicef-drp/cso-toolkit/pull/360)), with a field check to run on a user's own computer ([#354](https://github.com/unicef-drp/cso-toolkit/pull/354)); the vendoring manifest carries the Python package as one folder entry, in R and Python ([#348](https://github.com/unicef-drp/cso-toolkit/pull/348)); the dashboard run fails when a data source's token is refused ([#359](https://github.com/unicef-drp/cso-toolkit/pull/359)); one map of country groups for every sector, in R only: `dw_groupings()` reads the Country and Region Metadata release at a pinned commit, and `dw_aggregate_groupings()` (the new name of `dw_regions()`, which stays as a deprecated name) aggregates to every grouping by default ([#362](https://github.com/unicef-drp/cso-toolkit/pull/362)). MINOR: `dw_regions()` is renamed and changes its default (see NEWS, Migration notes). |
| `v0.16.0` | 2026-12-14 | Stata reaches parity with R and Python: from eight public commands to fifty, every current R and Python function with a Stata command of the same name (paths, keys and session switches, aggregation weighted by the World Bank population, API caches and fetches, provenance, deposit checks and staging, collaboration, vendoring, profiles, reports, the auditor and scaffolding), CSV and TSV in `dw_save` and `dw_use`, and `net install` ([#407](https://github.com/unicef-drp/cso-toolkit/pull/407), [#408](https://github.com/unicef-drp/cso-toolkit/pull/408), [#426](https://github.com/unicef-drp/cso-toolkit/pull/426), [#428](https://github.com/unicef-drp/cso-toolkit/pull/428), [#430](https://github.com/unicef-drp/cso-toolkit/pull/430), [#432](https://github.com/unicef-drp/cso-toolkit/pull/432), [#434](https://github.com/unicef-drp/cso-toolkit/pull/434), [#435](https://github.com/unicef-drp/cso-toolkit/pull/435), [#437](https://github.com/unicef-drp/cso-toolkit/pull/437), [#439](https://github.com/unicef-drp/cso-toolkit/pull/439), [#441](https://github.com/unicef-drp/cso-toolkit/pull/441)); Python gains `dw_groupings()`, `dw_aggregate_groupings()`, `dw_publish()` and `dw_verbosity()`; one naming scheme, with the old names kept as deprecated ([#406](https://github.com/unicef-drp/cso-toolkit/pull/406)), also when a file is used on its own; seven worked examples tested in every language ([#405](https://github.com/unicef-drp/cso-toolkit/pull/405)); the README lists every function and shows unicefData and datalib ([#418](https://github.com/unicef-drp/cso-toolkit/pull/418)); fixes [#410](https://github.com/unicef-drp/cso-toolkit/issues/410)–[#413](https://github.com/unicef-drp/cso-toolkit/issues/413). The #334 field check on a sector laptop is still to be done. MINOR: old names warn, four `verbose` defaults change, and Stata's `dw_save` and `dw_use` change behaviour (see NEWS, Migration notes). |
| `v0.17.0` | 2026-12-21 | The run, its records and the indicator register (R): `dw_run()` runs any part of a repository's pipeline from its run plan and gives a verdict per node and for the run ([#465](https://github.com/unicef-drp/cso-toolkit/pull/465)); `dw_log_output()` and `dw_log_compare()` move into the toolkit from DW-Production's project profile ([#464](https://github.com/unicef-drp/cso-toolkit/pull/464)); `dw_indicator_register()` reads and checks a sector's indicator register, and `dw_run()` reads it first ([#466](https://github.com/unicef-drp/cso-toolkit/pull/466)); Python and Stata follow after the DW-Production pilot. ILO fetches stop warning and keep the caller's version, and a Python fetcher's error no longer prints credentials ([#473](https://github.com/unicef-drp/cso-toolkit/pull/473)); the run summary counts each kind of unverified finding ([#481](https://github.com/unicef-drp/cso-toolkit/pull/481)); every public function has a parity case again, and a gap now fails the checks ([#488](https://github.com/unicef-drp/cso-toolkit/pull/488)); a missing Python test dependency fails a full run ([#490](https://github.com/unicef-drp/cso-toolkit/pull/490)); the handbook explains how a run is wired and is corrected where it had fallen behind ([#461](https://github.com/unicef-drp/cso-toolkit/pull/461), [#463](https://github.com/unicef-drp/cso-toolkit/pull/463), [#484](https://github.com/unicef-drp/cso-toolkit/pull/484)). MINOR: additive; Python's ILO default moves from the latest version to "1.0", and the run summary's headline text changes (see NEWS, Migration notes). |
| `v0.18.0` | 2026-12-22 | Comparisons that check their keys: `dw_compare()` stops on a missing or repeated key in R and Python, where it dropped the column or joined many to many ([#498](https://github.com/unicef-drp/cso-toolkit/pull/498), closes #455); `dw_indicator_register_seed()` seeds a sector's deep dives from a reference, so the register's downstream check starts clean (R; [#501](https://github.com/unicef-drp/cso-toolkit/pull/501), closes #500); a CSV reference that is not UTF-8 names its file and line ([#504](https://github.com/unicef-drp/cso-toolkit/pull/504), closes #503); the parity case for blank text cells checks an `NA` cell ([#496](https://github.com/unicef-drp/cso-toolkit/pull/496), closes #478); the road-to-1.0 plan records the v0.17.0 release ([#495](https://github.com/unicef-drp/cso-toolkit/pull/495)). MINOR: one breaking change, `dw_compare()`'s keys (see NEWS, Migration notes). |
| `v0.19.0` | 2026-12-23 | Where the register's files are: the schema's `layout:` puts the sector masters and the deep dives in a folder per sector, or anywhere in the metadata folder, and a register without it is read as before (R; [#518](https://github.com/unicef-drp/cso-toolkit/pull/518), closes #517); Stata's `dw_save` and `dw_compare` check their keys with `dw_isid`, as R and Python do ([#514](https://github.com/unicef-drp/cso-toolkit/pull/514), closes #512); examples show a placeholder instead of a real login name ([#519](https://github.com/unicef-drp/cso-toolkit/pull/519), part of #261). MINOR: one change to what existing code does, Stata's key check (see NEWS, Migration notes). |
| `v0.19.1` | 2026-12-23 | Patch: `dw_groupings()` reads the region release of 22 December 2026 by default, in R, Python and Stata ([#526](https://github.com/unicef-drp/cso-toolkit/pull/526)); a parity case checks that the three languages return the same table from the real release, fetched live ([#527](https://github.com/unicef-drp/cso-toolkit/pull/527)). One change to what existing code returns: a group code a project uses may no longer exist (see NEWS, Migration notes). |
| `v0.19.2` | 2026-12-24 | Patch: the indicator register's own files can sit in a `_system/` folder, and `dw_indicator_register(write = TRUE)` can write a comparison table for each sector (R; [#534](https://github.com/unicef-drp/cso-toolkit/pull/534)). A register without either is read as before. |
| `v0.19.3` | 2026-12-25 | Patch: `dw_groupings()` checks a release file it fetches against the commit that `ref` names before freezing it (R, Python; [#546](https://github.com/unicef-drp/cso-toolkit/pull/546), for #528); its examples use `WB_INCOME`, which the default release has ([#542](https://github.com/unicef-drp/cso-toolkit/pull/542)); its help shows how to pin a release ([#544](https://github.com/unicef-drp/cso-toolkit/pull/544)), and the handbook lists the releases there are ([#538](https://github.com/unicef-drp/cso-toolkit/pull/538)). |
| `v0.19.4` | 2026-12-25 | Patch: `dw_use()` refuses the URL of the region release file and names `dw_groupings(ref = )`, which checks the file against its commit before it freezes it (R, Python, Stata; [#553](https://github.com/unicef-drp/cso-toolkit/pull/553), for #552). Code that read that file with `dw_use()` now stops. |
| `v0.20.0` | 2026-12-28 | The breaking clean-up. The old names of the functions renamed in v0.16.0 stop (R, Python; [#562](https://github.com/unicef-drp/cso-toolkit/pull/562), for #363): rename the calls before you update, and the update lists them. One rule in R, Python and Stata for a cell of whitespace only, for folding strings in `dw_compare()` and for a first deposit ([#559](https://github.com/unicef-drp/cso-toolkit/pull/559), for #320). New: `dw_run()` keeps the records of each run in a folder of its own and copies a producer's run to the shared stores (R); a reviewer's `dw_save()` checks the file it wrote against the deposit and writes a review file; `dw_compare(report = TRUE)` writes a detailed report of the differences; `dw_download_raw()` and `dw_download_files()` save source files as published; `dw_apply_time_window()` takes `by` (#456); Stata has its own `dw_run` (#462). R's `dw_aggregate_data_v2()` is faster when there are many groups, with the same results. See NEWS, Migration notes. |
| `v0.20.1` | 2026-12-28 | Patch: R's `dw_api_fetch()` passes `ref =` to the fetcher. `...` now comes straight after `cache_key`, so `refresh` and the other optional arguments are taken only when named in full; before, R read `ref = "<sha>"` as `refresh` and fetched `main` (R; [#609](https://github.com/unicef-drp/cso-toolkit/pull/609), for #606). An argument after `cache_key` with no name now stops. |
| `v0.20.2` | 2026-12-29 | Patch: `dw_download_raw()` and `dw_download_files()` keep a gzip file made of several parts, such as the World Population Prospects 2024 files; before, they refused it although it was whole (R, Python, Stata; [#624](https://github.com/unicef-drp/cso-toolkit/pull/624) and [#626](https://github.com/unicef-drp/cso-toolkit/pull/626), for #620). `dw_map_drive()` gives up after 3 seconds on a drive that does not answer, or 15 for a share it has just mapped (R, Python, Stata; [#626](https://github.com/unicef-drp/cso-toolkit/pull/626), for #617). |
| `v0.21.0` | 2026-12-29 | The frozen fetch. `dw_api_fetch()` keeps what it gets in an open format that R, Python and Stata share, checks the copy before it reads it, and keeps the copy an overwrite replaces ([#641](https://github.com/unicef-drp/cso-toolkit/pull/641) and [#643](https://github.com/unicef-drp/cso-toolkit/pull/643), for #307, #601, #607 and #616). A reviewer's session never replaces fetched data. **Rename before you update:** `cache_key` is `fetch_key`, and the arguments that replace data are `overwrite` ([#631](https://github.com/unicef-drp/cso-toolkit/pull/631)); `dw_api_cached()` was removed. Replacing a deposit needs `force`, and one rule for a missing cell and for `dw_merge()`'s column names, in every language ([#637](https://github.com/unicef-drp/cso-toolkit/pull/637), for #605 and #614). New: warnings with codes ([#635](https://github.com/unicef-drp/cso-toolkit/pull/635), for #602), a name of your choice in the records ([#633](https://github.com/unicef-drp/cso-toolkit/pull/633), for #261), a header with producer and reviewer in reports ([#639](https://github.com/unicef-drp/cso-toolkit/pull/639), for #615), stricter script checks ([#647](https://github.com/unicef-drp/cso-toolkit/pull/647), for #570) and one folder per language for the vendored copy ([#649](https://github.com/unicef-drp/cso-toolkit/pull/649), for #454). |
| `v0.22.0` | 2026-12-30 | The publisher. `dw_mode` can be `publisher`, and `dw_publish()` then stops unless the deposit and Z: hold the same file and record ([#675](https://github.com/unicef-drp/cso-toolkit/pull/675) and [#683](https://github.com/unicef-drp/cso-toolkit/pull/683), for #604). Each role keeps a report, and a reviewer's run adds a missing file to Z: ([#677](https://github.com/unicef-drp/cso-toolkit/pull/677) and [#681](https://github.com/unicef-drp/cso-toolkit/pull/681), for #663). A producer's Stata session writes to the deposit and to Z: ([#671](https://github.com/unicef-drp/cso-toolkit/pull/671) and [#673](https://github.com/unicef-drp/cso-toolkit/pull/673)). `dw_save()` and `dw_use()` say when only one of the two has the file, and a producer does not save straight on Z: ([#685](https://github.com/unicef-drp/cso-toolkit/pull/685)). A replaced download is kept ([#656](https://github.com/unicef-drp/cso-toolkit/pull/656), for #601), and every warning has a code ([#658](https://github.com/unicef-drp/cso-toolkit/pull/658) and [#660](https://github.com/unicef-drp/cso-toolkit/pull/660), for #602). `dw_api_fetch()` takes a source of your own, and the age of a frozen fetch is shown and checked ([#688](https://github.com/unicef-drp/cso-toolkit/pull/688), for #608 and #603). A run lists every file it read and every file it fetched ([#692](https://github.com/unicef-drp/cso-toolkit/pull/692)), `dw_use()` leaves a record of a file that has none, and `dw_unzip()` extracts a source's zip with a record of each file ([#694](https://github.com/unicef-drp/cso-toolkit/pull/694)). The three languages give the same results by default ([#665](https://github.com/unicef-drp/cso-toolkit/pull/665) and [#667](https://github.com/unicef-drp/cso-toolkit/pull/667)); in Python `wb` now returns countries only. See NEWS, Before you update. |
| `v0.23.0` | 2026-12-31 | Files in the repository first. A project can say, with the block `places` in `cso_project.yml`, where the original of each data file is kept: in the repository, on Teams or on Z:. `dw_save()`, `dw_use()`, fetches, downloads and zip files then follow it, with the same record in the three places ([#706](https://github.com/unicef-drp/cso-toolkit/pull/706) and [#709](https://github.com/unicef-drp/cso-toolkit/pull/709), for #32). `dw_sync_places()` brings a folder in step and records files placed by hand, `dw_commit_manifests()` commits the records and never the data, and the publisher's check looks for them in Git ([#711](https://github.com/unicef-drp/cso-toolkit/pull/711), for #680). Without the block, files are kept where they were. An Excel file that SharePoint repackaged is the same file ([#704](https://github.com/unicef-drp/cso-toolkit/pull/704), for #679). `dw_use_fetch()` reads a saved fetch and never calls the API ([#709](https://github.com/unicef-drp/cso-toolkit/pull/709)). A release needs a green Stata QA run and has a test report ([#700](https://github.com/unicef-drp/cso-toolkit/pull/700) and [#702](https://github.com/unicef-drp/cso-toolkit/pull/702)). MINOR: see NEWS, Before you update. |
| `v0.24.0` | 2026-12-31 | Old copies on Z:, and zip files among the inputs. A reviewer can replace one old copy on Z: with the deposit's file, with `dw_replace_z()`; the old copy is kept (R, Python, Stata; [#721](https://github.com/unicef-drp/cso-toolkit/pull/721), for #680). `reads.yml` and the report list the zip that `dw_unzip()` extracted, no longer each file taken from it, and a zip without a record gets one (R, Python, Stata; [#719](https://github.com/unicef-drp/cso-toolkit/pull/719), for #717). `dw_isid()` is much faster on large tables, and needs the package `vctrs` (R; [#723](https://github.com/unicef-drp/cso-toolkit/pull/723), for #708). |
| `v0.25.0` | 2026-12-31 | Population by age and sex, from the UN. `dw_pop()` reads the UN Population Division's figures by default, by sex and by any range of ages, as estimates or, when asked for by name, projections; `source = "wb"` gives the World Bank's, as before. The default weights of `dw_aggregate_groupings()` are the UN's population too, and data for years after its latest estimate stop the call until it names `pop_type`. Every call shows the options it used (R, Python, Stata; [#727](https://github.com/unicef-drp/cso-toolkit/pull/727), for #589). Has a "Before you update" list |
| `v0.25.1` | 2027-01-01 | `dw_use()` works in new projects again. In R, v0.22.0 to v0.25.0 stopped it wherever `dw_review.R` was not vendored, which is every project created with `vendor = TRUE`; `dw_api_fetch()` had the same fault for a reviewer's frozen text file, and since v0.23.0 `dw_save()` for `.xlsx` files. New projects get `dw_publish.R` and `dw_review.R` (R, Python, Stata; [#739](https://github.com/unicef-drp/cso-toolkit/pull/739), for #737). No figure changes |
| `v0.25.2` | 2027-01-01 | `net install` works again in Stata. From v0.16.0 to v0.25.1 it stopped with "package file too long": Stata takes at most 100 files in a package. The Stata files are now three packages, and `stata/install_cso_toolkit.do` installs them with one line ([#746](https://github.com/unicef-drp/cso-toolkit/pull/746)). No command and no figure changes |
| `v1.0.0` | _committed API_ | Still open: a second repository vendors the helpers without modification (chosen on 31 December 2026; it has to move to `v0.25.1`), the Stata field check passes ([#334](https://github.com/unicef-drp/cso-toolkit/issues/334)), and four quiet weeks from `v0.25.0`. The other gates are met; see [#447](https://github.com/unicef-drp/cso-toolkit/issues/447). |

**What 1.0 will promise.** From `v1.0.0`, code that calls the toolkit as
documented keeps working until `v2.0.0`: the public functions and their
defaults, the rules of the three roles, the codes of errors and warnings,
and the files the toolkit writes. The run plan and the indicator register
stay outside the promise until a second repository uses them. The full list,
and which kind of change needs which version number, is in the handbook:
[What 1.0 promises](https://unicef-drp.github.io/cso-toolkit/handbook/chapters/44-versioning-release.html#sec-promise).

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
| **Stata suites** (`stata/tests/test_*.do`) | Stata's own behaviour, in 48 suites, one per command family: the IO contract and guards, collaboration, paths and keys, provenance, deposit checks, frozen API fetches, aggregation, vendoring, scaffolding, profiles, reports and the auditor, the help-file examples and use cases, and an installation with `net install`. **Not run in CI** (GitHub's runners have no Stata licence): `sh tools/certify` runs them where Stata is installed and records them in the parity certificate. |
| **Conformance harness** (`conformance/`, `.github/workflows/conformance.yml`) | R and Python round-trip the shared fixture and must agree within 1e-9; runs on push / PR to `main` and `develop`. Stata has no CI job ([#133](https://github.com/unicef-drp/cso-toolkit/issues/133)). |
| **Parity certificate** (`sh tools/certify`, `.github/workflows/parity-certificate.yml`) | The cross-language cases in `conformance/cases/` run in R, Python and Stata locally; `--record` commits `.parity/<hash>.json`; CI verifies a passing certificate on PRs into `main`. |
| **Coverage floors** (`tools/coverage.R`, `tools/coverage_gate.py`) | CI measures how much of the R and Python code the tests run, on Linux, and fails below the floors in `tools/coverage_floors.json` (R 90% of lines, Python 85% of lines and branches). Stata is not measured. |
| **API-surface lock** (`conformance/fixtures/expected/api_surface.json`) | Every public R and Python function and Stata command, with its arguments; a change to the public surface must change the lock in the same pull request. |
| **Python smoke test** (`python/tests/manual/smoke_test.py`) | Round-trip behaviour, provenance sidecar, mode contract, B1–B4 regressions. **Manual-only** — run via `python python/tests/manual/smoke_test.py`. |
| **Python error-envelope test** (`python/tests/manual/error_envelope_test.py`) | Every public raise carries the standard envelope. **Manual-only.** |
| **R manual smoke** (`r/tests/manual/check_consumer_side.R`) | End-to-end vendoring scenario against `api.github.com`. **Manual-only.** |
| **GitHub Actions** (`.github/workflows/r-check.yml`) | Runs `R CMD check` (which invokes the R `testthat` suite) across `ubuntu-latest` (R release + devel), `macos-latest` (release), and `windows-latest` (release) on pushes and PRs to `main` and `develop` that touch the package (see each workflow's `paths-ignore`); `.github/workflows/python-tests.yml` runs the Python pytest suite on the same three systems. The Python manual and R-manual layers above are **not run in CI**. |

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
| **Regression tests**: a fixed bug stays fixed; new ones are named `REG-<issue>` (Stata tags them with the issue number) | ✓ | ✓ | ✓ | With the unit tests |
| **Error envelopes**: every refusal says what failed, why, and how to fix it (`[cso_toolkit.<function>] …`) | ✓ | ✓ | ✓ | With the unit tests |
| **Package check** | `R CMD check`, target 0 errors / 0 warnings / 0 notes, on R release and devel | — | — | CI |
| **Coverage floor**: the share of code the tests run, which CI will not let fall | ≥ 90% of lines (`covr`) | ≥ 85% of lines and branches (`coverage.py`) | not measured | CI, Linux ([`tools/coverage_floors.json`](tools/coverage_floors.json)) |
| **Parity cases**: the same call gives the same result in every language that has the function | ✓ | ✓ | ✓ | `sh tools/certify --record` commits a certificate (`.parity/`); CI requires a passing one on pull requests into `main` |
| **Golden outputs**: expected results are committed files, so a change that moves every language the same way still shows | ✓ | ✓ | ✓ | In the parity cases ([`conformance/fixtures/expected/`](conformance/fixtures/expected/)) |
| **Conformance round trip**: R and Python process the shared fixture and agree within 1e-9 | ✓ | ✓ | — | CI |
| **API-surface lock**: a public function or argument cannot change without the lock file changing in the same pull request | ✓ | ✓ | ✓ | CI ([`api_surface.json`](conformance/fixtures/expected/api_surface.json)) |
| **Repository checks**: version stamps, parity case files, the handbook's generated tables, the shared test fixtures and this README's function lists agree with the code | ✓ | ✓ | ✓ | `sh tools/check`, the pre-push hook, and CI |

---

## License and citation

Code under [MIT](LICENSE); documentation under CC BY 4.0.

> UNICEF Chief Statistician Office, *cso-toolkit: Shared helpers and
> operating model for child-indicator data warehousing*, v0.25.2 (2027),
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
