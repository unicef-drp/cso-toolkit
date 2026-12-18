# `dw_run()`: plan, 18 December 2026

Status: **draft for review**. Nothing is implemented. Design issue: #462 and its two comments. Handbook background: "Wiring the run" (#461).

## 1. Goal

One R function, `dw_run()`, runs any part of a repository's pipeline: the whole of it, one sector, one domain of a sector, or one indicator. It does this the same way at every level, interactively in RStudio or unattended. It also has a mode that only loads data that has already been produced.

Two files hold the facts, each in one place:

- `run_plan.yml` says how the pipeline is wired: sectors, domains, steps.
- `indicators.yml` (the indicator register) says what is produced: one entry per indicator, with basic metadata.

Conductors stop listing their children. R comes first; Python and Stata follow once the R version has run in DW-Production.

## 2. What exists today (DW-Production `dev`, f78635a)

- **The runner.** `run_DW-Production.R` has `run_r()` and `run_stata()`. They log, time, catch errors and hard-fail on a missing conductor. A sector is switched on by uncommenting its line. Only gn is on.
- **The conductors.** Each sector conductor runs its steps its own way:
  - gn, ed and im wrap each `source()` in a `tryCatch()` and print `STEP i/n` with `cat()`, so those lines never reach the run log;
  - nt, cl and hva call `source()` directly.
- **cpd already has a domain level.** `cpd/00_run_cpd.R` keeps a vector `cpd_domains` (cm, ecd, pt, fgm, wt): commenting out an element skips that domain.
- **cm has one script per indicator.** `cpd/cm/00_run_cm.R` runs a setup step (`regional_classification.R`), then 13 indicator scripts, then an assembly step:
  - The indicator scripts are named `PT_…_dw.R`, and each writes `<code>.csv`.
  - They run in a fixed order with dependencies: each `_PRJ` script before its `_TND` script.
  - The assembly step reads every `<code>.csv` and writes the domain file with `dw_save`.
  - The indicator scripts find their own code **by position** in the `helix_codes` vector, so that vector must never be reordered.
- **Other sectors use multi-indicator scripts.** ed, nt, im, ws, hva and gn have no per-indicator scripts: one script makes many indicators.
- **The codelist control already exists.** `010_metadata/cl_unicef_indicator.csv` is a frozen copy of CL_UNICEF_INDICATOR (821 codes, with source URL, date and SHA-256). Next to it is `indicator_codes_pending.csv` (2 codes). `dw_check_indicator_codes()` stops a write whose INDICATOR is in neither. It is called in ed, econ and others.
- **The run records.** The profile keeps `dw_created_files`, `dw_compare_log` and `dw_repro_problems` (filled by `dw_log_output()` and `dw_log_compare()`), plus `dw_run_summary(sector)`, which writes `last_run_<sector>.json`. All are kept for the whole run, so the runner skips the JSON when more than one sector runs.
- **Make targets** such as `make run-ed` source a conductor directly, without the runner.

## 3. Design

### 3.1 The plan: `run_plan.yml`

The plan holds wiring only. Comment out a line or a block to turn that part off.

```yaml
code_root: 01_dw_prep/012_codes          # step paths are relative to this
register: 01_dw_prep/010_metadata/indicators.yml

sectors:
  gn:
    steps:
      - gn/01_gn_get_data_api.R
      - gn/02_gn_aggregate.R

  ed:
    steps:
      - ed/01_uis_sdg_bulk.R
      - ed/02_aggregate_uis_sdg.R
      - ed/03_lp_wb_nat_aggr.R

  cpd:
    setup: [cpd/0_cpd_dataflow.R]        # runs before any domain of cpd
    domains:
      cm:
        setup: [cpd/cm/00_cm_setup.R]    # helix_codes + regional classification
        finish: [cpd/cm/00_cm_assemble.R]
        # cm's indicators and their scripts are in the register
      pt:
        steps: [cpd/pt/00_run_pt.R]      # an existing conductor as a single step
```

A node is a sector or a domain. It has up to four parts, run in this order:

1. `setup`: runs whenever anything under the node runs.
2. `steps`: the node's own work (multi-indicator scripts, or an existing conductor).
3. The node's indicator scripts, if the register gives indicators of this node a `script:`. They run in register order, after their `needs:`.
4. `finish`: runs after a full run of the node, but not after a single-indicator run (§3.4).

An existing conductor can be a node's single step, so a sector moves over without a rewrite.

### 3.2 The register: `indicators.yml`

The register holds one entry per indicator. Adding an indicator means adding an entry, in a PR that the sector lead reviews. Official names come from the codelist; the register adds what the codelist lacks.

```yaml
codelist: 01_dw_prep/010_metadata/cl_unicef_indicator.csv

indicators:
  ED_ANAR_L02:
    sector: ed
    status: active                 # active | pending | retired
    dataflow: UNICEF:EDUCATION(1.0)
    output: dw_ed.csv              # the deposit file that holds it
    lead: <team handle>

  PT_F_20-24_MRD_U18_PRJ:
    sector: cpd
    domain: cm
    status: active
    dataflow: UNICEF:PT_CM(1.0)
    output: cm/PT_CM.csv
    script: cpd/cm/PT_F_20-24_MRD_U18_PRJ_dw.R
    lead: <team handle>

  PT_F_20-24_MRD_U18_TND:
    sector: cpd
    domain: cm
    script: cpd/cm/PT_F_20-24_MRD_U18_TND_dw.R
    needs: [PT_F_20-24_MRD_U18_PRJ]   # runs after it, and pulls it in on a single run
    status: active
    dataflow: UNICEF:PT_CM(1.0)
    output: cm/PT_CM.csv
    lead: <team handle>

  WT_NEET:
    sector: cpd
    domain: wt
    status: pending
    name: Percentage of youth (aged 15-24 years) not in education, employment or training
    # name only for a code not yet in the codelist; replaces indicator_codes_pending.csv
```

The indicator codes and script names are real. The dataflows and output file names in these examples are placeholders.

The fields:

| Field | Required | Meaning |
|---|---|---|
| `sector` | yes | A sector in the plan. |
| `domain` | no | A domain of that sector in the plan. |
| `status` | yes | `active`, `pending` (requested, not yet in the codelist) or `retired`. |
| `dataflow` | yes | The SDMX dataflow it is published in. |
| `output` | yes | The deposit file that holds it, relative to the sector's working-data folder. `load` reads it. |
| `lead` | yes | The sector lead's team handle, not a person's name. |
| `script` | no | The script that makes it, when it has one of its own (cm style). |
| `needs` | no | Codes whose scripts must run first. |
| `name` | only if `pending` | The proposed name. For a code in the codelist the name comes from the codelist, and giving one that differs is a warning. |

### 3.3 The calls

```r
dw_run()                                     # the whole plan
dw_run(sector = "gn")
dw_run(sector = "cpd", domain = "cm")
dw_run(indicator = "PT_F_20-24_MRD_U18_TND") # finds cpd/cm through the register
dw_run(sector = c("gn", "ed"))
dw_run(sector = "gn", action = "load")       # read the deposited outputs, run nothing
dw_run(indicator = "ED_ANAR_L02", action = "load")
dw_run(action = "plan")                      # check the files, list what would run
dw_run_indicators()                          # inside a step: the codes asked for, or NULL
```

The arguments:

| Argument | Default | Meaning |
|---|---|---|
| `sector`, `domain`, `indicator` | `NULL` | The selection. `domain` needs `sector`, unless `indicator` finds it. |
| `action` | `"export"` | `"export"`, `"load"` or `"plan"`. |
| `plan` | `<projectFolder>/run_plan.yml` | The plan file. |
| `log_file` | `NULL` | `NULL` derives `logs/dw_run_log_<branch>_<user>.txt`; a path overrides it; `FALSE` turns the log off. |
| `quit_on_failure` | `!interactive()` | Exit status 1 when an unattended run fails; RStudio is never closed. |
| `verbose` | `NULL` | Resolved like every other toolkit function (`dw_verbosity()`). |

### 3.4 What runs, level by level

| Selection | Runs |
|---|---|
| whole | every sector in the plan, in order |
| sector | its `setup`, `steps`, indicator scripts, then each domain in order, then its `finish` |
| domain | the sector's `setup`, then the domain's `setup`, `steps`, indicator scripts and `finish` |
| indicator with a `script` | the `setup` of its sector and domain, the scripts of its `needs` (recursively), then its own script; no `finish` |
| indicator without a `script` | the `setup` and `steps` of its node, with `dw_run_indicators()` set to the code; no `finish` |

Two notes:
- **Why a single-indicator run skips `finish`.** The finish step assembles all of the node's indicators into the deposit file. On a single-indicator run, that file would mix one fresh indicator with old ones. The fresh result is in the indicator's own output (cm: `<code>.csv`), and `action = "load"` reads the deposit.
- **What `dw_run_indicators()` returns.** It gives the selected codes to the steps; a step that supports it keeps only those rows. A step that ignores it makes everything, and nothing breaks.

### 3.5 Actions

- **`export`** runs what §3.4 selects. Writes go where `dw_mode` sends them; the run keeps records and gives a verdict.
- **`load`** runs nothing. It reads each selected indicator's `output` with `dw_use()`, keeps the selected codes (all of a node's codes when a node is selected), and returns one data frame (`dplyr::bind_rows`). It makes no writes.
- **`plan`** validates (§3.7) and prints the steps the same call would run with `export`, with their order. It returns them invisibly as a data frame.

`dw_run()` never changes `dw_mode`. Re-running without touching the deposit is reviewer mode.

### 3.6 Safety rules

- **Before anything runs:**
  - It checks that the profile is loaded (`projectFolder`).
  - It checks that the checkout has not moved since the profile was sourced (`repoBranch`/`repoCommit` against `.dw_git_info()`).
  - It runs the §3.7 validation, so a gap stops the run at the start, not halfway.
- **Producer mode and indicator runs.** In producer mode a single-indicator `export` is refused with an envelope error. Its partial outputs would land in the canonical deposit. The error suggests reviewer mode or `action = "load"`.
- **Failure handling.** A step that fails ends its node, because later steps of the node depend on it. The run goes on with the next domain or sector, and the verdict says errors.
- **Steps run in the global environment**, as the runner and conductors do today, so the objects one step makes are there for the next.

### 3.7 Validation (`action = "plan"`, before every run, and in the consumer's `tools/check`)

**The plan:**
- every step file exists;
- every `.R` (a `.do` is refused in v1);
- no sector or domain name repeated.

**The register:**
- every code is in the codelist, or is `pending` with a `name`;
- every `sector` and `domain` exists in the plan;
- every `script` exists;
- every `needs` code exists, is in the same node, and has no cycle;
- every `output` is unique per node;
- `lead` and `dataflow` are set;
- a `name` that differs from the codelist gives a warning.

**After an export, for each node** (outputs are read back from where they were written):
- a code produced but not registered: **error**;
- a code registered `active` but not produced: **warning**;
- a code produced while `retired`: **warning**.

This control means the register cannot quietly go stale: the run proves what the register claims.

### 3.8 Console, log, records, verdict

- **Lines.** `▶️ Running <step>`, `✅ Completed <step> | Duration`, `❌ Error in <step> | Message`, each with `[timestamp] `, printed with `message()` and written to the log. The icons are written as `\u` escapes and their meanings are those in "Reading the console". A domain gets a heading line; the run gets 🚀 at the start.
- **`log_message()`.** While a run is on, it is bound in the global environment if the profile has none, and removed at the end. Existing scripts that call it, and the profile's `.dw_runlog()`, then write into the run log.
- **Nesting.** A `dw_run()` called inside a step reuses the open log, adds to the same records, and gives no verdict of its own.
- **Records per sector.** Before and after each sector, `dw_run()` counts the entries in the profile's `dw_created_files`, `dw_compare_log` and `dw_repro_problems`, and gives the new ones to that sector. Each `dw_compare_log` entry is a list with `summary$added`, `summary$removed` and `summary$changed`, as DW-Production's `dw_log_compare()` writes it.
- **The verdict**, per sector and for the run, is one of the runner's four: clean, differs, unverified, errors. It uses the same wording as today, so the dashboards and people reading the console see nothing new.
- **JSON summary.** When one sector ran and the profile defines `dw_run_summary()`, it is called, as today. With several sectors, it is skipped, as today, until `dw_run_summary` moves into the toolkit (§6, step 4).
- **The return value.** `dw_run()` returns, invisibly, a list: the steps with their status and duration, the records and the verdict for each sector, and the overall verdict.

## 4. Decisions for JP

Each has a recommendation; nothing below is settled until you say so.

| # | Question | Recommendation | Why |
|---|---|---|---|
| D1 | Name: `dw_run()` or `dw_conductor()` | `dw_run()` | Toolkit names are verbs (`dw_save`, `dw_use`, `dw_stage`); "conductor" stays the name of the files. |
| D2 | Register format and place | YAML, `01_dw_prep/010_metadata/indicators.yml` | Comments, optional fields, readable diffs; it sits next to the codelist. |
| D3 | Names in the register | Only for `pending` codes | The codelist is the official home of names. Two homes drift. |
| D4 | Does the register replace `indicator_codes_pending.csv`? | Yes, through `status: pending` | One list of codes that are not yet official. `dw_check_indicator_codes()` reads the register instead. |
| D5 | Single-indicator export in producer mode | Refuse | Partial outputs in the canonical deposit. |
| D6 | `finish` on a single-indicator run | Skip | It would assemble one fresh indicator with stale ones. |
| D7 | A failed step | Ends its node; the run goes on | Same as the runner today. |
| D8 | Records | Count the profile's registries now | No change to DW-Production's helpers; per-sector records today. |
| D9 | Stata (`.do`) steps | Not in v1 | Stata batch never reports an error through its exit code; it needs a log check of its own. |
| D10 | Where the plan lives | The repository root, `run_plan.yml` | The first file a reader looks for, next to the profile. |

## 5. The toolkit work (R, one PR into `develop`)

- **`r/R/dw_run.R`.** Exports `dw_run()` and `dw_run_indicators()`. Internal helpers:
  - the plan and register readers;
  - the validator;
  - the selector, which turns a call into an ordered list of steps;
  - the step executor;
  - the records counter;
  - the verdict.
  Envelope errors use the `[cso_toolkit.dw_run]` prefix.
- **Templates.** `templates/run/run_plan.yml` and `templates/run/indicators.yml`, small and commented, with generic sector codes. The scaffolders are not changed yet.
- **Tests** (`r/tests/testthat/test-dw_run.R`), in a temporary project with fake steps and a fake codelist:
  - selection at each level;
  - commented-out nodes;
  - `needs` order and pull-in;
  - `finish` skipped on an indicator run;
  - validation errors, each with its envelope (missing file, unknown sector, unknown code, a `needs` cycle, a name mismatch);
  - a failing step and the run going on;
  - the four verdicts from fake registries;
  - nesting;
  - the stale profile;
  - the producer-mode refusal;
  - `load` with and without indicators;
  - the `plan` output;
  - the after-export register checks.
  Every test passes `quit_on_failure = FALSE`.
- **Parity.** R only. Python and Stata are registered as gaps, as the parity rules require for an R-only function. The coverage note goes in `book/_data/coverage.json`, owned by "Profiles and the mode switch".
- **Handbook.** A subsection "`dw_run()`: one runner for every level" in "Wiring the run", with the generated badge. The existing subsections keep describing DW-Production's runner as it is, and say that `dw_run()` replaces `run_r()`.
- **NEWS.** An "Added" entry.
- **Done means:**
  - the new tests and the full R suite pass;
  - `sh tools/check` passes;
  - the book renders with no warnings.

## 6. Order of work

1. **This plan, agreed.** D1–D10 answered; the issue is updated to match.
2. **Toolkit PR (R).** As §5. Reviewed and merged into `develop`. Not released yet.
3. **DW-Production pilot,** in DW-Production's thread, on a branch with the toolkit vendored from `develop`:
   1. Seed `indicators.yml` with a one-off script:
      - codes and their sector from the INDICATOR column of each deposited output;
      - domains from the folder;
      - `script` from cm/pt/fgm/ecd file names;
      - `pending` entries from `indicator_codes_pending.csv`;
      - `dataflow` from the outputs;
      - `lead` from the team handles.
      A person then reviews it.
   2. Write `run_plan.yml` for gn and cpd. For cm, split `00_run_cm.R` into a setup step (keeps `helix_codes`, which the indicator scripts read by position) and an assembly step (`finish`).
   3. Run the runner and `dw_run()` in reviewer mode on the same commit, and compare: same outputs, byte for byte, and the same verdict.
   4. Only then replace the runner's sector lines with `dw_run()`, and the `make run-<sector>` targets with `dw_run(sector = …)`.
4. **With #363:** move `dw_log_output`, `dw_log_compare` and `dw_run_summary` into the toolkit. The JSON summary is then written per sector for any run.
5. **Python, then Stata,** with the same plan and register files, so one repository's pipeline can be driven from any of the three.
6. **Release** with the next minor version, after the pilot.

## 7. Risks

- **Dependence on position.** The cm scripts find their code by position in `helix_codes`. The pilot must keep that vector in a setup step, and the register must never be the thing that orders it. Later, each script could ask `dw_run_indicators()` for its code instead. That is a change to the scripts, so it belongs to DW-Production.
- **Hidden dependencies between steps** through objects in the global environment. A single-indicator run that skips a step another one silently relies on will fail. `needs` makes the known ones explicit, and the pilot's comparison run finds the rest.
- **Two files to keep in step.** Validation (§3.7) runs before every run and in `tools/check`, so a plan and a register that disagree fail early.
- **Register upkeep.** The seeding script does the first pass. Afterwards, an indicator added without an entry fails the export check, which is the point of the control.
- **A slow `load`** on large deposit files over Teams. `cols =` and the INDICATOR filter keep it small; caching is not in v1.
