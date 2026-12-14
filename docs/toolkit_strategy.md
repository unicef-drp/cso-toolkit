# Toolkit strategy — `unicef-drp/cso-toolkit`

> Canonical source. The handbook chapter "Vendoring and updates" covers
> the same ground for readers.

## Why a separate toolkit repo

The helpers in `00_functions/` (`dw_io.R`, `dw_api.R`, `cso_toolkit_sync.R`, the DBM submission template, the roles document) are **not specific to DW-Production**. They encode a shared workflow:

- Producer / reviewer mode contract + publisher publication boundary
- Mode-aware file IO with provenance sidecars
- Mode-aware API caching with deposit-side persistence
- Sector-comparison reporting
- The DBM pre-deposit checklist

Other CSO repositories — `unicef-drp/UNPD-Population`, `unicef-drp/datalib-dev`, and any future deposit-bearing repository — need the same primitives. Today, each would have to vendor its own copy of these files, with the same drift risk that the cross-sector API audit (2026-05-23) found in the GitHub-regional-metadata fetches (4 CSVs read independently in 5 sectors with no shared vintage record).

**`unicef-drp/cso-toolkit`** is the single source of truth for these primitives. Consuming repositories vendor copies at a specific tagged version, with explicit producer-driven refresh.

## What lives in cso-toolkit

| Subtree | Content |
|---|---|
| `r/R/` | Canonical R helper source files (`dw_io.R`, `dw_api.R` and siblings) |
| `python/src/` | The Python package `cso_toolkit` |
| `stata/src/` | The Stata commands (`dw_save.ado`, `dw_use.ado` and the rest) |
| `templates/` | Repo-neutral templates: `dbm_submission_template.md`, sector-script scaffolds |
| `docs/` | Canonical operational docs: `roles_and_workflow.md`, `mode_contract_integration.md` |
| `r/tests/testthat/`, `python/tests/`, `stata/tests/` | Unit tests for each language |
| `conformance/` | The cross-language parity cases and the certificate harness |
| `book/` | The handbook |
| `r/DESCRIPTION` | Version + dependencies (CRAN-style, even if never published to CRAN) |
| `NEWS.md` | Per-version release notes |
| Git tags `v0.1.0-rc1`, `v0.2.0`, ... | Semantic versioning |

## What does NOT live in cso-toolkit

- DW-Production's profile or sector code
- DW-Production's `_config_template/user_config.yml`
- Sector-specific data, indicator lists, or pipeline conductors
- Anything that references a specific sector's domain

## Vendoring (not sourcing)

Each consuming repository **copies** the cso-toolkit files into its own
`00_functions/` directory. The copies are tracked in git for that repo;
they freeze the vintage. There is no live `source()` from a network
location at session start.

This pattern was chosen over `devtools::install_github("unicef-drp/cso-toolkit")` because:

1. **Reproducibility**: every consuming repo's git history shows exactly which helper code was in effect at any commit. No "the repo's pinned version was X but the running R session installed Y".
2. **Producer-controlled refresh**: cso-toolkit updates are not automatically pulled. The producer reviews release notes, decides if the new vintage is appropriate, and explicitly refreshes.
3. **Reviewer offline reproducibility**: A reviewer with no network access can still re-run the full pipeline because the vendored helpers are right there in the repo.
4. **Cross-language symmetry**: Stata equivalents follow the same model (the `cso-toolkit/stata/src/` ado-files get copied into the project's `ado/` folder, or the PERSONAL adopath). A package model wouldn't fit Stata well.

The `00_functions/.toolkit_manifest.yml` file records the vendored vintage. `00_functions/cso_toolkit_sync.R` provides the check / diff / pull / sync / update workflow.

## Workflow when cso-toolkit updates

```
                  cso-toolkit (upstream release tags)
                             │
            (cso_toolkit_check() at session start, or in the
             consumer's tools/check)
                             │
                             ▼
              ┌──────────────────────────────────────────┐
              │ Behind the manifest's target_version?    │
              │   offline; both modes: a warning with    │
              │   the cso_toolkit_sync() command         │
              │ Newer upstream tag? (producer mode only) │
              │   a notice with cso_toolkit_diff() and   │
              │   cso_toolkit_sync()                     │
              └──────────────────────────────────────────┘
                             │
                 (the producer decides)
                             │
                ┌────────────┴─────────────┐
                ▼                          ▼
      cso_toolkit_diff(target_version)   do nothing (keep pinned)
      cso_toolkit_sync(target_version)
       * prints the release notes
       * rewrites the vendored files
       * re-pins the manifest
      cso_toolkit_update(tag)
       * the same on a new branch, runs the
         consumer's tests, commits; never pushes
```

The latest-tag lookup is producer-only: reviewer mode forbids the
network call (`dw_apis_allowed = FALSE`). The `target_version`
comparison is offline, so it runs, and warns, in both modes. Reviewers
run against whatever vintage the producer has pinned; to validate
against a different vintage, they use a separate producer-mode session.
`cso_toolkit_check`, `cso_toolkit_diff`, `cso_toolkit_pull`,
`cso_toolkit_sync` and `cso_toolkit_update` exist in R, Python and
Stata.

## History

**Phase 1** (May 2026): the helpers lived in the first consumer's
`00_functions/` as if vendored from a v0.0.0, with a stub
`cso_toolkit_sync.R`.

**Phase 2** (done): this repository was created, the helpers and the
templates moved here, and `v0.1.0-rc1` and `v0.2.0` were tagged on
2026-05-24.

**Phase 3** (ongoing): other consumers adopt the same vendoring pattern.

## See also

- `00_functions/README.md` — what's in each helper
- `00_functions/.toolkit_manifest.yml` — current vendored vintage
- `00_functions/cso_toolkit_sync.R` — check / diff / pull / sync / update helpers
- `00_documentation/roles_and_workflow.md` — the broader role model the toolkit serves
- World Bank `EduAnalyticsToolkit` (Stata equivalent of the same pattern): <https://github.com/worldbank/EduAnalyticsToolkit>
