# Mode-contract integration

How to wire the `dw_mode` (producer / reviewer) contract into a sector
profile and its conductor scripts. This is the operational counterpart to
[roles_and_workflow.md](roles_and_workflow.md): roles_and_workflow.md says
*who does what*; this file says *how to make the code enforce it*.

## 1. The user_config.yml contract

Each user keeps a personal block in `~/.config/user_config.yml`:

```yaml
jdoe:
  githubFolder: "C:/GitHub/mytasks"
  teamsRoot: "C:/Users/jdoe/UNICEF/Chief Statistician Office - Documents"
  dw_mode: "reviewer"                                  # producer | reviewer | publisher
  sandboxRoot: "C:/Users/jdoe/dw-repro"                # only used when dw_mode = reviewer
```

`dw_mode` is **required**. Profile loading must hard-fail if it is absent —
defaulting to either side is unsafe (defaulting to producer corrupts the
deposit; defaulting to reviewer surprises a DBM mid-deposit).

## 2. profile_DW-Production.R derivation

After reading the user block, derive seven globals from `dw_mode`:

| Global | Producer mode | Reviewer mode |
|---|---|---|
| `teamsFolder` | user's actual Teams sync root | `sandboxRoot` |
| `teamsRawData` | `teamsFolder/01_dw_prep/011_rawdata` | `sandboxRoot/01_dw_prep/011_rawdata` |
| `teamsWrkData` | `teamsFolder/01_dw_prep/013_wrkdata` | `sandboxRoot/01_dw_prep/013_wrkdata` |
| `teamsFolderCanonical` | identical to `teamsFolder` | user's actual Teams sync root (read-only) |
| `teamsRawDataCanonical` | identical to `teamsRawData` | `teamsFolderCanonical/01_dw_prep/011_rawdata` |
| `teamsWrkDataCanonical` | identical to `teamsWrkData` | `teamsFolderCanonical/01_dw_prep/013_wrkdata` |
| `dw_apis_allowed` | `TRUE` | `FALSE` |

The `*Canonical` aliases let reviewer-mode code *read* the deposit (for
compare-against-canonical) without ever *writing* to it. Producer mode
collapses them to the same path.

Also emit a prominent mode banner at load time:

```
⚠️ PRODUCER mode — writes will land in the Teams deposit.
   Use this mode only when you intend to promote outputs to canonical.
```

or

```
✅ REVIEWER mode — writes isolated to <sandboxRoot>.
   Canonical deposit at <teamsFolderCanonical> is read by code but never written.
```

## 3. Conductor-level shadow pattern

The single most important integration point. At the top of each sector's
`0_execute_conductor.R`, after sourcing the profile, **shadow the globals**:

```r
# After computing outputdir for this run (with branch-slug isolation):
finaldir <- file.path(outputdir, "final")

# Conductor-level shadow: redirect downstream reads/writes without per-script edits
teamsRawData    <- teamsRawDataCanonical   # reviewer-mode: read canonical inputs
teamsWrkData    <- finaldir                # reviewer-mode: writes go to sandbox final
dwWrkData       <- finaldir                # same
```

Why a shadow at conductor level and not per-script: sector codebases have 10–40
scripts each that reference these globals. Editing each one breaks the diff
audit. Shadowing once at the conductor lets every downstream script keep its
existing code and still get mode-correct paths.

## 4. Branch-slug isolation (nt-pattern, optional but recommended)

```r
branch <- tryCatch(
  system("git rev-parse --abbrev-ref HEAD", intern = TRUE),
  error = function(e) "main"
)
branch_slug <- gsub("[^A-Za-z0-9._-]", "-", branch)

canonical_outputdir <- file.path(teamsRawData, sector, "output")
outputdir <- if (branch %in% c("main", "dev", "master")) {
  canonical_outputdir
} else {
  file.path(canonical_outputdir, "branches", branch_slug)
}
```

This composes with the mode contract: in reviewer mode, `teamsRawData` is
already under `sandboxRoot`, so feature-branch outputs land under
`<sandboxRoot>/.../sector/output/branches/<slug>/` and the canonical deposit
is never touched even when the reviewer is on a feature branch.

## 5. The dw_require_no_api() defence in depth

Even with the mode contract enforced at the profile, individual API helpers
must check again. Every entry point that hits a remote calls:

```r
dw_require_no_api(context = "UIS bulk download")  # stops in reviewer mode
```

It stops with a `[cso_toolkit.dw_require_no_api]` envelope when
the session may not call an API: it returns only when `dw_mode` is
`producer` and `dw_apis_allowed` is `TRUE`. `dw_api_fetch()`
needs no such call: it reads the sandbox's or the canonical frozen copy first, and
stops with `[cso_toolkit.dw_api] Reviewer mode forbids live API calls`
only when it would fetch (there is no frozen copy, or `overwrite = TRUE`), by
the same rule. Any sector-internal script that talks
to a remote outside `dw_api_fetch()` should call `dw_require_no_api()`
first.

## 6. Stata side

In Stata, `dw_load_config` reads the same YAML and sets `$dw_mode`,
`$teamsWrkData`, `$teamsRawData`, the `*Canonical` globals,
`$dwZDrive` and `$sandboxRoot`; `dw_profile_create` writes a
`profile_<repo>.do` that calls it. `dw_save` and `dw_use` apply the
same mode contract as R and Python, so a Stata `save` routed through
`dw_save` lands in the sandbox in reviewer mode.

## 7. Collaboration model: single- and multi-producer projects

`dw_mode` is per person and per session. How many people may *produce* is a
property of the project, set in `cso_project.yml` at the repository root and
committed, so it is the same for every collaborator:

```yaml
schema: cso_project/1
collaboration: multi-producer      # single-producer | multi-producer
collaboration_since: 2026-11-20
members: [jdoe, kbarnes]           # optional, informational
```

No file means `single-producer`: one Database Manager owns the deposit and
the toolkit behaves as it always has. Use `multi-producer` for co-authored
projects where several people produce and the producer and reviewer roles
swap over time. It is not a third mode: modes are per person, so a mode
could not guarantee that every collaborator runs under the same rules.

Wiring:

1. **Profile.** `dw_profile_create()` emits a block that calls
   `dw_collaboration(root = rootFolder, reload = TRUE)` and prints the
   model at load; `dw_profile_review()` warns when the repository is
   multi-producer and the profile lacks the block. `dw_collaboration()`
   caches `dw_collaboration_model`, `dw_project_file` and
   `dw_session_start` as session globals (Python: `_state`). A profile
   without the block still works: the model is resolved on the first
   `dw_save()`.
2. **Switching.** Run `dw_set_collaboration("multi-producer", root =
   rootFolder, members = ...)` in a producer session and open one pull
   request with `cso_project.yml` and the baselined sidecars. The baseline
   marks earlier artefacts as project-owned without touching their
   `sha256`, so the switch raises no alarms and leaves no lineage gap.
3. **What changes.** In a multi-producer project, `dw_save()` (non-reviewer
   sessions) refuses to replace an output whose bytes no longer match its
   sidecar, or that another user wrote after the session started (except
   a version that is committed and unchanged: it came with a `git pull`),
   unless `takeover = TRUE`; it records `previous_sha256`, `previous_user`,
   `previous_written_at`, `git_branch` and `git_commit` in every sidecar.
   `dw_api_fetch()` replaces another user's frozen copy only with
   `overwrite = TRUE` and keeps the previous fetch in the new provenance.
4. **New co-authors** set `dw_mode: reviewer` in their own
   `user_config.yml` until they start producing; the project file decides
   the rest.
5. **Stata.** `dw_save.ado` applies the same guards (`takeover` option)
   (#168), without Python since #334: the OS hasher, clock and git
   through `shell`. Where `shell` cannot run, a multi-producer Stata
   write stops unless `takeover` is passed. Switch
   the project from any of the three languages: `dw_set_collaboration()`
   in R or Python, or `dw_set_collaboration multi-producer, root()
   members()` in Stata. Each writes the same `cso_project.yml` and
   baseline, and each is refused in reviewer mode.

See the handbook chapter "Roles and the mode contract", section
"Collaboration model", for the rationale and a worked example.

## 8. Verification checklist for a new sector

When a sector adopts the contract:

1. `source("profile_DW-Production.R")` with `dw_mode: "reviewer"` produces a
   green banner.
2. `<sector>/0_execute_conductor.R` writes `finaldir` and shadows the three
   globals before any other script is sourced.
3. No script inside `<sector>/` calls a remote without going through
   `dw_api_fetch()` (grep for `httr::GET`, `httr::POST`, `httr::request`,
   `RETRY`, `read.csv\("http`).
4. A reviewer-mode end-to-end run produces every artifact under
   `sandboxRoot`; `mtime` of the canonical deposit is unchanged before/after.
5. A producer-mode end-to-end run produces every artifact under the canonical
   deposit, as today.
6. `<sector>/N_compare_vs_warehouse.R` runs in reviewer mode and produces a
   per-segment report under `<sandbox>/.../<sector>/output/temp/`.

Steps 4–6 are the operational definition of "the sector adopts the mode
contract."
