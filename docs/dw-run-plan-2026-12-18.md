# `dw_run()`: plan, 18 December 2026 (v3: v2 after red-team review, plus the check action)

Status: **draft for review**. Nothing is implemented. Design issue: #462. Handbook background: "Wiring the run" (#461). v2 folds in the red-team review of v1: see §8 for what changed and why.

## 1. Goal

One R function, `dw_run()`, runs any part of a repository's pipeline: the whole of it, one sector, one domain of a sector, or one indicator. It does this the same way at every level, interactively in RStudio or unattended. It also has a mode that only loads data that has already been produced, and it never reports success for a run it could not check.

Each fact has one place:

| Fact | Where | Kept by |
|---|---|---|
| How the pipeline is wired: sectors, domains, steps, per-indicator scripts and their order | `run_plan.yml` | developers |
| Which indicators exist, with basic metadata | `010_metadata/indicators/<sector>.yml`, one file per sector | each sector's lead |
| Official indicator names | `010_metadata/cl_unicef_indicator.csv` (frozen CL_UNICEF_INDICATOR) | refreshed from the SDMX registry |
| All of the above in one table, for Stata, Excel and dashboards | `010_metadata/indicator_register.csv`, **generated**, never edited | `dw_indicator_register()` |

Conductors stop listing their children. R comes first; Python and Stata follow once the R version has run in DW-Production.

## 2. What exists today (DW-Production `dev`, f78635a)

- **The runner.** `run_DW-Production.R` has `run_r()` and `run_stata()`.
  - A sector is switched on by uncommenting its line, and only gn is on.
  - No active line calls `run_stata()`; there are 8 old `.do` files under `012_codes`, but nothing runs them.
  - The runner declares 🎯 "all outputs reproduce" whenever nothing differs and nothing is unverified. That includes a run that made no comparison at all (lines 171–188). gn's conductor had to add a comparison to stop that false clean.
- **The conductors.** Each sector conductor runs its steps its own way:
  - gn, ed and im wrap each `source()` in a `tryCatch()` and print `STEP i/n` with `cat()`, so those lines never reach the run log;
  - nt, cl and hva call `source()` directly.
- **cpd already has a domain level.** `cpd/00_run_cpd.R` keeps a vector `cpd_domains` (cm, ecd, pt, fgm, wt): commenting out an element skips that domain.
- **cm has one script per indicator.** `cpd/cm/00_run_cm.R` runs a setup step (`regional_classification.R`), then 13 indicator scripts, then an assembly step:
  - The indicator scripts are named `PT_…_dw.R`, and each writes `<code>.csv`.
  - They run in a fixed order with dependencies: each `_PRJ` script before its `_TND` script.
  - The assembly step reads every `<code>.csv` and writes the domain file with `dw_save`.
  - The indicator scripts find their own code **by position** in the `helix_codes` vector, so that vector must never be reordered.
- **Other sectors use multi-indicator scripts.** ed, nt, im, ws, hva and gn have no per-indicator scripts: one script makes many indicators, and several indicators share one output file (gn: `dw_gn.csv`).
- **The codelist control.** `010_metadata/cl_unicef_indicator.csv` is a frozen copy of CL_UNICEF_INDICATOR (821 codes, with source URL, date and SHA-256). Next to it, `indicator_codes_pending.csv` holds 2 codes, with the columns INDICATOR, INDICATOR_NAME, DATAFLOW, REQUESTED_ON, REPLACES and NOTE. `dw_check_indicator_codes()` stops a write whose INDICATOR is in neither. It is called in ed, econ and other sectors.
- **The run records.** The profile keeps `dw_created_files`, `dw_compare_log` and `dw_repro_problems` (filled by its own `dw_log_output()` and `dw_log_compare()`), plus `dw_run_summary(sector)`, which writes `last_run_<sector>.json`. All are kept for the whole run, so the runner skips the JSON when more than one sector runs.
- **Stata reads YAML only through a hand-rolled parser** for a documented subset (`dw_load_config.ado:13`). It reads CSV natively.

## 3. Design

### 3.1 The plan: `run_plan.yml`

The plan holds all the wiring. Comment out a line or a block to turn that part off.

```yaml
code_root: 01_dw_prep/012_codes          # step paths are relative to this
register:  01_dw_prep/010_metadata/indicators   # one <sector>.yml per sector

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
    setup: [cpd/0_cpd_dataflow.R]          # runs before any domain of cpd
    domains:
      cm:
        setup: [cpd/cm/00_cm_setup.R]      # keeps helix_codes: the scripts read their code by position
        indicators:                        # run order = list order
          - {code: PT_F_20-24_MRD_U15,     script: cpd/cm/PT_F_20-24_MRD_U15_dw.R}
          - {code: PT_F_20-24_MRD_U18_PRJ, script: cpd/cm/PT_F_20-24_MRD_U18_PRJ_dw.R}
          - {code: PT_F_20-24_MRD_U18_TND, script: cpd/cm/PT_F_20-24_MRD_U18_TND_dw.R,
             needs: [PT_F_20-24_MRD_U18_PRJ]}
          # … the other ten
        finish: [cpd/cm/00_cm_assemble.R]
      pt:
        steps: [cpd/pt/00_run_pt.R]        # an existing conductor as a single step
```

A node is a sector or a domain. It has up to four parts, run in this order:

1. `setup`: runs whenever anything under the node runs.
2. `steps`: the node's own work (multi-indicator scripts, or an existing conductor).
3. `indicators`: per-indicator scripts, in list order. `needs` names codes of the same node that must run first.
4. `finish`: the assembly. It runs after a full run of the node, but not after a single-indicator run (§3.4).

An existing conductor can be a node's single step, so a sector moves over without a rewrite.

### 3.2 The register: one YAML file per sector, plus a generated CSV

The register describes indicators; it holds no wiring. There is one file per sector, and the sector comes from the file name. Adding an indicator means adding an entry, in a PR that the sector lead reviews; one file per sector also lets `CODEOWNERS` send each file to its lead.

```yaml
# 01_dw_prep/010_metadata/indicators/cpd.yml: the cpd sector's indicators.
defaults:                          # apply to every entry unless it says otherwise
  lead: <team handle>
  status: active

indicators:
  PT_F_20-24_MRD_U18_PRJ:
    domain: cm
    dataflow: UNICEF:PT_CM(1.0)
    output: cm/PT_CM.csv

  WT_NEET:
    domain: wt
    status: pending
    name: Percentage of youth (aged 15-24 years) not in education, employment or training
    dataflow: UNICEF:WT(1.0)
    output: wt/dw_wt.csv
    requested_on: 2026-12-04
    replaces: WT_ADLS_15-19_ED_NEET
```

The indicator codes are real. The dataflows and output file names here are placeholders.

The fields:

| Field | Required | Meaning |
|---|---|---|
| `domain` | when the plan's sector has domains | A domain of the sector in the plan. |
| `status` | yes (or from `defaults`) | `active`, `pending` (requested, not yet in the codelist) or `retired`. |
| `dataflow` | yes | The SDMX dataflow it is published in. |
| `output` | yes | The deposit file that holds it, relative to the sector's working-data folder. `load` reads it. |
| `lead` | yes | The sector lead's team handle, not a person's name. |
| `name` | only for `pending` | The proposed name. Every other name comes from the codelist. |
| `requested_on`, `replaces`, `note` | no | As in today's pending list. |

**The generated table.** `dw_indicator_register()` reads every `<sector>.yml` and validates it (§3.7). It adds each code's name from the codelist, or the proposed name for a pending code, and returns one table. With `csv =`, it writes `010_metadata/indicator_register.csv`:
- one row per indicator, sorted by INDICATOR;
- the columns INDICATOR, NAME, SECTOR, DOMAIN, STATUS, DATAFLOW, OUTPUT, LEAD, REQUESTED_ON, REPLACES, NOTE and SOURCE_FILE.

The CSV is committed, so that Stata (`import delimited`) and anyone in Excel can read it without R or Python. A PR that adds an indicator also shows the new CSV row, with its official name, so the reviewer sees what the code means. `dw_run(action = "plan")` and the consumer's `tools/check` rebuild the table in memory and fail when the committed CSV differs: the CSV is either current or the check is red.

### 3.3 The calls

```r
dw_run()                                     # the whole plan
dw_run(sector = "gn")
dw_run(sector = "cpd", domain = "cm")
dw_run(indicator = "PT_F_20-24_MRD_U18_TND") # finds cpd/cm through the plan and the register
dw_run(sector = c("gn", "ed"))
dw_run(sector = "gn", action = "load")       # read the deposited outputs, run nothing
dw_run(indicator = "ED_ANAR_L02", action = "load")
dw_run(action = "plan")                      # dry run: validate, list what would run
dw_run(sector = "cpd", action = "check")     # code, deposit, plan and register agree? metadata complete?
dw_run_indicators()                          # inside a step: the codes asked for, or NULL
dw_indicator_register(csv = "01_dw_prep/010_metadata/indicator_register.csv")
```

The arguments:

| Argument | Default | Meaning |
|---|---|---|
| `sector`, `domain`, `indicator` | `NULL` | The selection. `domain` needs `sector`, unless `indicator` finds it. |
| `action` | `"export"` | `"export"`, `"load"`, `"plan"` or `"check"`. |
| `on_error` | `if (interactive()) "stop" else "continue"` | §3.6. |
| `plan` | `<projectFolder>/run_plan.yml` | The plan file. |
| `log_file` | `NULL` | `NULL` derives `logs/dw_run_log_<branch>_<user>.txt`; a path overrides it; `FALSE` turns the log off. |
| `quit_on_failure` | `!interactive()` | Exit status 1 when an unattended run fails; RStudio is never closed. |
| `verbose` | `NULL` | Resolved like every other toolkit function (`dw_verbosity()`). |

### 3.4 What runs, level by level

| Selection | Runs |
|---|---|
| whole | every sector in the plan, in order |
| sector | its `setup`, `steps` and `indicators`, then each domain in order, then its `finish` |
| domain | the sector's `setup`, then the domain's `setup`, `steps`, `indicators` and `finish` |
| an indicator with its own script | the `setup` of its sector and domain, the scripts of its `needs` (recursively), then its own script; no `finish` |
| an indicator made by a shared step | the `setup` and `steps` of its node, with `dw_run_indicators()` set to the code; no `finish` |

Two notes:
- **A single-indicator run returns the fresh rows.** It reads them from the indicator's own output (cm: `<code>.csv`) and returns them, and the message says where they are. Without this, `load` after a single-indicator run would show the old values, because the domain file was not reassembled.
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
- **Producer mode and single-indicator runs:**
  - An indicator **with its own script** may be exported. Its script writes only its own file, and that file is complete. The verdict then says that the domain file was not reassembled, and gives the call that does it (`dw_run(sector = "cpd", domain = "cm")`).
  - An indicator **made by a shared step** is refused, with an envelope error. The filtered step would write a partial sector file into the canonical deposit. The error suggests reviewer mode, `action = "load"`, or a run of the whole node.
- **`on_error = "stop"`** (the default in RStudio) logs the error, then raises it again. RStudio shows it, `traceback()` works, and the objects are still in the session for debugging.
- **`on_error = "continue"`** (the default when unattended) writes the error and its call stack into the log, ends that node (later steps of the node depend on it), and goes on with the next domain or sector. The verdict says errors.
- **Steps run in the global environment**, as the runner and conductors do today, so the objects one step makes are there for the next. One environment per sector is a candidate after the pilot (§7).

### 3.7 Validation (`action = "plan"`, before every run, and in the consumer's `tools/check`)

**The plan:**
- every step and script file exists;
- every step is `.R` (a `.do` is refused in v1);
- no sector or domain name is repeated;
- every `needs` code is in the same node, comes earlier in the list, and has no cycle.

**The register:**
- every file parses, with errors that name the file and line;
- every code is in the codelist, or is `pending` with a `name`;
- no code is in two files;
- every `domain` exists in the plan under the file's sector;
- `lead`, `status`, `dataflow` and `output` are set;
- every code in `indicator_codes_pending.csv` is `pending` in the register (during the pilot, until that file is retired);
- the committed `indicator_register.csv` equals what the generator makes now.

**The plan against the register:**
- every code the plan lists is registered under the same sector and domain;
- every `active` code is in a node of the plan;
- an output file belongs to one node only: many indicators share a file, but two nodes never write the same one.

**After an export, for each node** (outputs are read back from where they were written):
- a code produced but not registered: **error**;
- a code registered `active` but not produced: **warning**;
- a code produced while `retired`: **warning**.

This control means the register cannot quietly go stale: the run proves what the register claims.

### 3.8 Console, log, records, verdict

- **Lines.** `▶️ Running <step>`, `✅ Completed <step> | Duration`, `❌ Error in <step> | Message`, each with `[timestamp] `, printed with `message()` and written to the log. The icons are written as `\u` escapes and their meanings are those in "Reading the console". A domain gets a heading line; the run gets 🚀 at the start.
- **`log_message()`.** While a run is on, it is bound in the global environment if the profile has none, and removed at the end. Existing scripts that call it then write into the run log.
- **Nesting.** A `dw_run()` called inside a step reuses the open log, adds to the same records, and gives no verdict of its own.
- **The records move into the toolkit.** `dw_log_output(path, note)` and `dw_log_compare(current, reference, by, numeric_value_cols, label)` become toolkit functions (R), with the same names and arguments as DW-Production's, so the profile's copies can be deleted at the pilot. #363 had planned this move for later. They record into `dw_run()`'s own run state, per sector and domain, not into globals. Called outside a run, they still print their result, as today.
- **The verdict**, per node and for the run, is one of four, with today's wording:
  - **errors:** a step failed;
  - **differs:** a comparison found added, removed or changed rows;
  - **unverified:** a comparison could not be made, **or the node wrote an output and compared nothing**;
  - **clean:** every output was written and compared, and none differs.
  A node with outputs and no comparison can no longer be called clean.
- **JSON summary.** When one sector ran and the profile defines `dw_run_summary()`, it is called, as today. Once the records are per node, `dw_run_summary` can move into the toolkit and write one JSON per sector for any run (§6, step 4).
- **The return value.** `dw_run()` returns, invisibly, a list: the steps with their status and duration, the records and the verdict for each node, the overall verdict, and, for a single-indicator run, the fresh rows.

### 3.9 `action = "check"`: how complete are the register and its metadata

`plan` is the dry run: it answers "what would this call run?". `check` answers a different question: are the code, the deposit, the plan and the register telling the same story, and how complete is each indicator's metadata? It runs nothing. It works on the same selection as any call (whole, sector, domain, indicator), prints a summary for each sector, and returns the full report invisibly as a data frame, one row per finding.

**1. Scripts against the register (static, a heuristic).**
- It scans the selected steps and scripts for string literals that are codes in the codelist or the register, or that look like codes (upper-case segments joined by `_`, such as `PT_F_20-24_MRD_U15`).
- It reports:
  - a code that a script names but the register does not;
  - a code that a script names but that is registered under another sector or domain;
  - a code-shaped literal that is in neither the codelist nor the register.
- The report says what this scan cannot see: codes built at run time, or read from a mapping file or from the source data. ed, for example, maps UIS codes through `ed_uis_unicef_ind.csv`.

**2. The deposit against the register (reliable for what is published now).** It reads each selected node's `output` files from the canonical deposit and compares their INDICATOR values with the register:
- a published code that is not registered: **error**;
- an `active` code that is not published: **warning**;
- a `retired` code that is still published: **warning**.

**3. The register against the plan:** the rules of §3.7.

**4. Metadata completeness.** A schema file next to the register, `indicators/_schema.yml`, lists the fields an entry may have, the ones it must have, and their allowed values.
- The toolkit's template schema has only the core fields of §3.2. A repository adds its own; DW-Production would add its results-based-management (RBM) fields.
- `check` reports, for each sector, the number of indicators, the share with each field filled, and the codes that are missing a required field.
- `required` is what the run's validation (§3.7) enforces. `expected` fields are reported but never fail a run, so a sector can fill them in over time.

```yaml
# 01_dw_prep/010_metadata/indicators/_schema.yml
fields:
  status:   {required: true, values: [active, pending, retired]}
  dataflow: {required: true}
  output:   {required: true}
  lead:     {required: true}
  domain:   {required: when the sector has domains}
  # results-based management fields: named by DW-Production (D11)
  sdg_indicator:  {expected: true}           # e.g. 3.2.1
  sp_result:      {expected: true}           # Strategic Plan result the indicator reports on
  unit:           {expected: true}
```

With `strict = TRUE`, any error makes `check` stop. For an unattended run (`quit_on_failure`) or a CI step, that means exit status 1.

## 4. Decisions

v2 values. A decision is settled once JP agrees.

| # | Question | v2 proposal | Why |
|---|---|---|---|
| D1 | Name | `dw_run()` | Toolkit names are verbs, and it joins the `dw_run_*` family of `dw_run_summary`. |
| D2 | Register format | One YAML file per sector, plus a generated, committed CSV | YAML for people (comments, defaults, small files with one owner each); CSV for Stata, Excel and dashboards; a check keeps the CSV current. **JP, 18 Dec.** |
| D3 | Names | In YAML only for `pending` codes; the CSV adds every name from the codelist | Names keep one home; the reviewer still sees them in the CSV diff. |
| D4 | The pending list | The register takes its columns now; `dw_check_indicator_codes()` reads the register after the pilot, and the pending list is then deleted | That function is DW-Production code used by several sectors; change it in DW-Production's thread. |
| D5 | Single-indicator export in producer mode | Allowed for an indicator with its own script; refused for one made by a shared step | Its own script writes a complete file; a filtered shared step writes a partial one. |
| D6 | `finish` on a single-indicator run | Skipped; the fresh rows are returned | It would assemble one fresh indicator with stale ones. |
| D7 | A failed step | `on_error`: stop in RStudio, continue unattended | Debugging needs the error and the objects at hand; an unattended run should not let one sector hide the others. |
| D8 | Records | `dw_log_output` and `dw_log_compare` move into the toolkit now; an output with no comparison is unverified | No dependence on DW's globals; closes the false clean. |
| D9 | Stata (`.do`) steps | Not in v1 | No active runner line uses one. |
| D10 | Where the plan lives | `run_plan.yml` at the repository root; `plan =` for another | The first file a reader looks for. |
| D11 | Which RBM fields, and which are required | **JP to name them.** The candidates in §3.9 are placeholders | The toolkit offers the mechanism; the fields belong to DW-Production. |
| D12 | Dry run and check | Two actions: `plan` (what would run) and `check` (are code, deposit, plan and register consistent; how complete is the metadata) | Different questions; `check` reads the deposit, `plan` does not. **JP, 18 Dec.** |

## 5. The toolkit work (R, one PR into `develop`)

- **`r/R/dw_run.R`.** Exports `dw_run()` and `dw_run_indicators()`. Internal helpers:
  - the plan reader;
  - the validator;
  - the selector, which turns a call into an ordered list of steps;
  - the step executor (with `on_error`);
  - the run state and records;
  - the verdict.
- **`r/R/dw_indicator_register.R`.** Exports `dw_indicator_register(dir, codelist, csv = NULL)`. It reads, validates and joins the per-sector YAML files, and writes the CSV.
- **`r/R/dw_log.R`.** Exports `dw_log_output()` and `dw_log_compare()`, ported from DW-Production's profile with the same arguments and behaviour. `dw_log_compare` calls `dw_compare()`.
- **Templates.** `templates/run/run_plan.yml` and `templates/run/indicators/example.yml`, small and commented, with generic sector codes. The scaffolders are not changed yet.
- **Tests**, in a temporary project with fake steps, a fake codelist and fake register files:
  - selection at each level;
  - commented-out nodes;
  - `needs` order and pull-in;
  - `finish` skipped, and fresh rows returned, on an indicator run;
  - every validation rule in §3.7, each with its envelope;
  - CSV freshness;
  - `on_error` stop and continue;
  - the four verdicts, including the new "output but no comparison";
  - nesting;
  - the stale profile;
  - the producer-mode rule both ways;
  - `load` with and without indicators;
  - the `plan` output;
  - the after-export register checks;
  - `dw_log_output` and `dw_log_compare` inside and outside a run.
  Every test passes `quit_on_failure = FALSE`.
- **Parity.** R only. Python and Stata are registered as gaps for the four new functions, as the parity rules require. The coverage notes go in `book/_data/coverage.json`, owned by "Profiles and the mode switch".
- **Handbook.** A subsection "`dw_run()`: one runner for every level" in "Wiring the run", with generated badges, covering the plan, the register and its CSV, the calls, the actions, single-indicator runs, the records and verdicts. The existing subsections keep describing DW-Production's runner as it is, and say that `dw_run()` replaces `run_r()`.
- **The check action** (§3.9): the script scan, the deposit comparison and the completeness report, with tests for each finding type and for `strict`. The template schema is `templates/run/indicators/_schema.yml`.
- **NEWS.** An "Added" entry.
- **Done means:**
  - the new tests and the full R suite pass;
  - `sh tools/check` passes;
  - the book renders with no warnings.

## 6. Order of work

1. **This plan, agreed.** D1–D10; #462 updated to match.
2. **Toolkit PR (R).** As §5. Reviewed and merged into `develop`. Not released yet.
3. **DW-Production pilot,** in DW-Production's thread, on a branch with the toolkit vendored from `develop`:
   1. Seed `010_metadata/indicators/<sector>.yml` with a one-off script:
      - codes and their sector from the INDICATOR column of each deposited output;
      - domains from the folders;
      - `pending` entries, with their extra columns, from `indicator_codes_pending.csv`;
      - `dataflow` and `output` from the outputs;
      - `lead` from the team handles.
      Each sector's lead then reviews their file. Generate and commit `indicator_register.csv`.
   2. Write `run_plan.yml` for gn and cpd. For cm, split `00_run_cm.R` into a setup step (which keeps `helix_codes`) and an assembly step (`finish`), and list the 13 scripts in the run order `00_run_cm.R` uses today.
   3. Delete the profile's own `dw_log_output` and `dw_log_compare`, in favour of the toolkit's.
   4. Run the runner and `dw_run()` in reviewer mode on the same commit, and compare: same outputs, byte for byte, and the same verdict. Expect one honest difference: a sector with outputs and no comparison now shows unverified.
   5. Only then replace the runner's sector lines with `dw_run()`, and the `make run-<sector>` targets with `dw_run(sector = …)`.
   6. After the pilot: `dw_check_indicator_codes()` reads the register, and `indicator_codes_pending.csv` is deleted.
4. **Move `dw_run_summary` into the toolkit,** so the JSON summary is written per sector for any run.
5. **Python, then Stata,** with the same plan and register files. Stata reads the generated CSV.
6. **Release** with the next minor version, after the pilot.

## 7. Risks

- **Dependence on position.** The cm scripts find their code by position in `helix_codes`. The pilot keeps that vector in cm's setup step. The plan's list order is the run order, which is a different order, and must not be confused with it. Later, each script could ask `dw_run_indicators()` for its code instead. That is a change to the scripts, so it belongs to DW-Production.
- **Hidden dependencies between steps** through objects in the global environment. A single-indicator run that skips a step another one silently relies on will fail. `needs` makes the known ones explicit, and the pilot's comparison run finds the rest. One environment per sector, after the pilot, would turn the rest into clear errors.
- **Conflicts in the generated CSV.** Two sector PRs both regenerate `indicator_register.csv`. Rows are sorted by code, so conflicts are rare and touch different lines; when one happens, run the generator again.
- **Porting `dw_log_compare`.** Its comparison semantics feed the verdict, so the port needs its own tests against DW-Production's current behaviour (same inputs, same counts).
- **More in v1.** Four functions instead of two. The added two are the ones that make the verdict trustworthy, so they are not optional.
- **A slow `load`** on large deposit files over Teams. `cols =` and the INDICATOR filter keep it small; caching is not in v1.

## 8. What changed from v1, and why

| Change | Reason |
|---|---|
| The per-indicator scripts, `needs` and their order moved from the register to the plan | v1 split one domain's wiring across two files with different owners. |
| The register is one YAML file per sector, plus a generated, committed CSV | JP's decision: YAML for people, CSV for Stata and Excel. |
| Names in YAML only for `pending` codes; the CSV adds the rest from the codelist | One home for names, still visible to a reviewer. |
| The pending list is absorbed now and retired after the pilot | The function that reads it is DW-Production code. |
| Producer-mode single-indicator export allowed for an indicator with its own script | v1's refusal blocked the correction workflow, when the file written is complete. |
| A single-indicator run returns the fresh rows | Otherwise `load` would show the old values. |
| `on_error`, stop in RStudio and continue unattended | Catching every error lost the traceback and the objects needed for debugging. |
| `dw_log_output` and `dw_log_compare` move into the toolkit; output without a comparison is unverified | v1 depended on DW's private globals and kept the runner's false clean. |
| The output rule is "an output belongs to one node" | v1's "every output is unique per node" was wrong: many indicators share one file. |
| v3: `action = "check"` and a schema file for metadata completeness, including RBM fields | JP, 18 Dec: check that the indicators in the scripts are registered, and how complete each indicator's metadata is. |
