# `dw_run()` and the indicator register: plan, 18 December 2026 (v10)

Status: **agreed for building, in five PRs** (§5). PR 1, the `dw_log` port, is #464, merged on 19 December; PR 2, the `dw_run()` core, is #465, and PR 3, the indicator register, is #466; both are in review. Design issue: #462. Handbook background: "Wiring the run" (#461). §9 lists what changed in each version, and why.

v8 (19 Dec) settles what "clean" means, where §3.10 contradicted itself: every output a node logged must be compared (D24, JP). It also has a run bind its own `log_message()` and put back the one that was there.

v9 (19 Dec) lets a sector log a file that it does not compare, on purpose: `dw_log_output(compare = FALSE)`, with a note that says why (D25, JP). DW-Production's trial of PR 1 showed pv logging four outputs and comparing one.

v10 (19 Dec) separates the writing of the handbook from the code (D22, amended by JP). A code PR keeps its help pages, its NEWS entry, the generated tables, and only the handbook edits that keep the book true to the code. A documentation thread writes the chapters and their sections, in PRs of its own. Each thread has a brief: `docs/brief-documentation-2026-12-19.md` and `docs/brief-coding-2026-12-19.md`.

v7 adds §3.14. It proposes `dw_run()` as the toolkit's implementation of DW-Production #447, the run-scope selector, so that the two issues become one design (D23, accepted by JP on 18 Dec).

v6 folds in two reviews of v5: a design red-team and a fact check against the code. It also adds JP's decisions of 18 December:
- units come from the spec tables;
- the production fields are nested;
- each sector has a master file, with optional deep-dive files per indicator;
- editing is improved in three stages.

The decisions kept from v5:
- **Everything lives under `01_dw_prep/010_metadata/`.** It holds the wiring of the run and, for each indicator: what the run needs, the reference metadata that RDM and the SDMX indicator profile publish, and how it reports on results.
- **The start is gradual.** The files are prefilled; most fields may stay blank; everything the register finds is a warning that never stops a run. That includes gaps, and drift from the deposit, the codelist or RDM.
- **Rules are made strict later,** one kind at a time, in `_schema.yml`, without a code change.

## 1. Goal

Two things, built together because each needs the other:

1. **One function for every level.** One R function, `dw_run()`, runs any part of a repository's pipeline: the whole of it, one sector, one domain of a sector, some indicators, or one indicator. In DW-Production it replaces the project conductor's `run_r()` lines and the `make run-sector` target.
   - It works the same way at every level, interactively in RStudio or unattended.
   - It can load data that has already been produced instead of running.
   - It never reports success for a run it could not check.
2. **One place for indicator metadata.** Each sector has a master file that lists its indicators and says how DW makes each one. Each indicator may also have a deep-dive file, with how it is described and how it reports on results. Each sector's owners keep both: its database manager and its unit chief, who also own the sector's records in RDM.
   - The files are prefilled from what already exists.
   - A check shows each team how complete its metadata is, and where the published copies (RDM, the codelist) differ from it.

Each fact has one place, all under `01_dw_prep/010_metadata/`:

| Fact | Where | Kept by |
|---|---|---|
| How the pipeline is wired: sectors, domains, steps, per-indicator scripts, their outputs and order | `run_plan.yml` | developers |
| A sector's indicators, and how DW makes each one | `register/<sector>.yml` (the sector master) | the sector's owners: its database manager and unit chief |
| How one indicator is described, and how it reports on results | `register/<sector>/<CODE>.yml` (the deep dive, optional) | the sector's owners: its database manager and unit chief |
| What each field means, which file it lives in, its type, whether it is required, its allowed values, where it is published | `register/_schema.yml` | the DW team |
| Frozen copies of outside sources: the codelist, the pending list, RDM | `reference/` | refreshed by a script, never edited |
| Tables made from all of the above, for Stata, Excel, dashboards, editors and the hand-off to RDM | `generated/` | `dw_indicator_register()`, never edited |

Conductors stop listing their children. R comes first; Python and Stata follow once the R version has run in DW-Production.

## 2. What exists today

The DW-Production facts below were checked at `dev` f78635a. **`dev` moved on to 4afab04 on 18 December** (DW-Production #442 and #444). Where they differ, these changes take precedence:
- **The vendored toolkit moved.**
  - The toolkit's R files are now in `00_functions/R/`, with the manifest at `00_functions/R/.toolkit_manifest.yml`.
  - DW-Production's own helpers are in `00_functions_dw/`, and the profile sources the two folders in that order.
  - `tests/testthat/test_functions_split.R` fails on any of these:
    - a file at the top of `00_functions/` other than its README;
    - a file in `R/` that is missing from the manifest, or differs from it;
    - a function defined in both folders.
  - The profile itself is in neither folder. Its own `dw_log_*`, defined after the sourcing, therefore still override a vendored copy, and the test does not see it.
- **The profile's line numbers moved by about +13.** The globals are at lines 703–706, `dw_log_output(path, note = "")` at 749, `dw_log_compare` at 794 and `dw_run_summary` at 878. The two helpers' code is unchanged.
- **The profile's git helper** is now `.dw_repo_git_info()`, because the toolkit's `dw_io.R` has its own `.dw_git_info(path)`.
- **The terms.** `run_DW-Production.R` is the project conductor, `profile_DW-Production.R` the project profile, and each `00_run_<code>.R` a sector conductor; file names are unchanged. JP chose these terms for the toolkit too (18 Dec), so this plan uses them. The project conductor at 4afab04:
  - Seven sectors are active: cme, econ, ed, gn, pv, spp and wt.
  - `run_r()` empties `dw_created_files`, `dw_compare_log` and `dw_repro_problems` before each conductor, and collects them into run totals afterwards, which the run summary reads.
  - `make run-sector SECTOR=<code>` runs one sector. It sources the profile and that sector conductor directly, not the project conductor (`Makefile:192–199`), so the project conductor's run log, verdict and exit status are not part of it.
- **Step scripts source the profile again.** The R step scripts of econ, gn, spp and wt start with `source("profile_DW-Production.R")`, unguarded; pv's `00_pv_setup.R:21` does so only when the profile is not loaded. Each re-source empties the run-record globals and sources the vendored toolkit again. Anything the toolkit keeps between calls must therefore survive its file being sourced again (PR 1).
- **A run-scope proposal.** DW-Production #447 (18 Dec) proposes one selector for whole, sector, domain, some-indicator and one-indicator runs. §3.14 maps it onto `dw_run()`.

### 2.1 The project conductor and the sector conductors

- **The project conductor.** `run_DW-Production.R` has `run_r()` (line 98) and `run_stata()` (line 74).
  - A sector is switched on by uncommenting its line, and only gn is on (line 136).
  - No line calls `run_stata()`.
  - There are 8 `.do` files under `012_codes`: 3 in hva and 5 in ws. The pipeline never runs them. `ws/parity_check_ws.R`, a standalone script run by hand, runs edited copies of the ws ones.
  - The project conductor writes its log to `logs/dw_run_log_<branch>_<user>.txt` (line 52).
  - It declares 🎯 "all outputs reproduce" unless there is an error, a difference or an unverified item (lines 176–188). That includes a run that compared nothing. gn's conductor had to add a comparison to stop that false clean (`00_run_gn.R:58–60`).
- **The conductors.** Each sector conductor runs its steps its own way:
  - gn, ed and im wrap each `source()` in a `tryCatch()` and print `STEP i/n` with `cat()`. Those lines never reach the run log, because `log_message()` writes to its own connection and nothing is sunk.
  - cl and hva call `source()` directly. nt calls `nt_stage()`, a plain `source()`.
- **gn logs in its conductor.** Its `dw_log_output()` and `dw_log_compare()` calls are in `gn/00_run_gn.R:52–68`, not in the two steps the conductor runs.
- **cpd already has a domain level.** `cpd/00_run_cpd.R:26–32` keeps a vector `cpd_domains` (cm, ecd, pt, fgm, wt). Commenting out an element skips that domain. `wt` is also a top-level sector.
- **cm has one script per indicator.** `cpd/cm/00_run_cm.R` runs a setup step (`regional_classification.R`), then 13 indicator scripts, then an assembly step:
  - **Run order.** The scripts run in a fixed order with dependencies (`1,12,2,13,3,…,11`), so that each `_PRJ` script runs before its `_TND` script.
  - **Outputs.** Each script writes `<code>.csv` with `dw_save(…, provenance = FALSE)` and logs nothing.
  - **Assembly.** The assembly step reads every `<code>.csv`, writes the domain file `CPD/PT_CM.csv` with `dw_save`, and logs that file (`00_run_cm.R:96–104`).
  - **Position.** Each script finds its own code **by position** in the `helix_codes` vector (e.g. `PT_F_20-24_MRD_U18_dw.R:554` uses `helix_codes[2]`), so that vector must never be reordered.
- **Other sectors use multi-indicator scripts.** ed, nt, im, ws, hva and gn have no per-indicator scripts. One script makes many indicators, and several indicators share one output file (gn: `dw_gn.csv`).
- **Output folders differ by sector.** The profile's `dw_sector_subpath()` (line 712) maps them: hva is `hva/2025`, im is `imm`, nt is the root and cpd is `CPD`.
- **The run records.** The profile keeps four globals: `dw_created_files`, `dw_compare_log`, `dw_repro_problems` and `dw_output_records` (lines 690–692).
  - Its `dw_log_output(path, note)` (line 736) records an output.
  - Its `dw_log_compare(current, reference, by, numeric_value_cols = NULL, value_cols = NULL, tol = 1e-5, label = NULL)` (line 781) records a comparison.
  - The project conductor's verdict reads the first three.
  - `dw_run_summary(sector)` (line 865) reads all four and writes `last_run_<sector>.json`. Its verdicts include NO-OUTPUT and UNCOMPARED.
  - The profile's own `dw_log_*` are defined after it sources the vendored toolkit, so they override any toolkit copy.
- **Profiles made by the toolkit's scaffolder** set no `repoBranch` or `repoCommit`; DW-Production's does.
- **Stata reads YAML only through a hand-rolled parser** for a documented subset (the toolkit's `stata/src/dw_load_config.ado:12–14`). It reads CSV natively.
- **DW-Production has no `tools/check`.** Its `tools/` holds only a template; its checks run through `make`.

### 2.2 How `010_metadata` is used

Scripts reach the folder through `dwMetaData`, which the profile sets to `01_dw_prep/010_metadata` (line 579). pv is the exception: it builds the path to `010_metadata/pv` itself (`pv/00_pv_setup.R:34`).

| File | Read by | What for |
|---|---|---|
| `cl_unicef_indicator.csv`, `indicator_codes_pending.csv` | `dw_check_indicator_codes()`, before writes in ed (steps 1–3), econ, spp and wt only | Stops a write whose code is neither official nor pending |
| `ed_uis_unicef_ind.csv` | ed, steps 1–2 | Maps UIS codes to UNICEF codes |
| `ed_indicator_labels.csv` | ed, step 3 | Labels written into the output |
| `gn_external_indicator_labels.csv` | gn, step 1 | Source labels, kept word for word, keyed by the source's own code |
| `hiv_indicator_reference_data.dta`, `helix_region_codes.dta` | hva (R, and the old `.do`) | An indicator reference merge; the region of each country |
| `pv/`: 4 files and a SHA-256 manifest | pv setup and aggregation | Frozen regions, population, labels and SDMX schema |
| `indicator_labels.md` | nothing (documentation) | The label convention |

### 2.3 Indicator metadata is already kept, in many places

- **Code lists.**
  - `cl_unicef_indicator.csv` is a frozen copy of CL_UNICEF_INDICATOR: 821 codes, with the columns INDICATOR and INDICATOR_NAME. Its source URL, date and SHA-256 are in the sidecar `cl_unicef_indicator.provenance.md`.
  - `indicator_codes_pending.csv` holds 2 codes, with the columns INDICATOR, INDICATOR_NAME, DATAFLOW, REQUESTED_ON, REPLACES and NOTE.
- **Spec tables in code.** Five sectors have a `*_indicator_spec()` function that returns one row per indicator. None has a dataflow column; wt keeps its dataflow in a separate constant, `WT_DATAFLOW`.

  | Spec | Columns |
  |---|---|
  | econ | INDICATOR, INDICATOR_LABEL, INDICATOR_LABEL_IDW, source, source_indicator, scale, aggregable, method, weight, universe, UNIT_MEASURE, UNIT_MULTIPLIER |
  | spp, wt | INDICATOR, INDICATOR_LABEL, INDICATOR_LABEL_IDW, source, source_indicator, aggregable, method, weight, UNIT_MEASURE, UNIT_MULTIPLIER |
  | pv | INDICATOR, source, aggregable, weight_key, UNIT_MEASURE |
  | gn | INDICATOR, aggregable, source, weight, definition |

  wt's file also lists retired codes and their replacements (`WT_RETIRED_CODES`).
- **Label files.** `ed_indicator_labels.csv`, `gn_external_indicator_labels.csv` and `pv/indicator_labels.csv`. Output labels differ from the codelist's names on purpose:
  - econ's label says what the series actually measures, and the codelist's name is kept beside it as INDICATOR_LABEL_IDW;
  - gn keeps source labels word for word;
  - one code can have different labels by sex (`indicator_labels.md`).
- **A table like RDM's, kept by one sector.** `hiv_indicator_reference_data.dta` covers 29 HIV indicators. It has domain, subdomain, description, SDG, SP, SOWC and Countdown flags, numerator, denominator, data source and data provider.
- **SDMX attributes are set in code.** UNIT_MEASURE, UNIT_MULTIPLIER, DATA_SOURCE, OBS_FOOTNOTE, SERIES_FOOTNOTE and OBS_STATUS each appear in 18 to 38 R files under `012_codes`. Those counts include archived scripts, templates and legacy copies of the cpd domains, so fewer scripts actually set them.
- **Codes move between sectors.** For example, `SPP_GDPPC` moved from spp to econ (`spp/01_spp_get_data_api.R:209`).

### 2.4 What unicefdata already holds

unicefdata (`develop` 6f534fa4, metadata synced on 14 December 2026) joins CL_UNICEF_INDICATOR with UNICEF's Reference Data Manager (RDM, `rdmapi.unicef.org`).
- The joined records are in `metadata/current/_unicefdata_indicators.yaml`.
- The full long texts are in `_unicefdata_indicator_details.yaml`. The main file cuts long definitions short: 92 end in "...", at 300 characters or less.
- RDM's vocabularies (sectors, domains, custodians, data sources, SDG targets) are in `_unicefdata_rdm_vocabulary.yaml`.

Of the 821 codes, this many have each field filled:

| Field | Codes |
|---|---|
| name | 821 |
| RDM record (with RDM's sector and domain) | 556 |
| dataflow | 500 |
| definition | 471 |
| numerator / denominator | 319 / 295 |
| aggregation method / aggregation population | 206 / 219 |
| custodian | 112 |
| indicator type (Impact, Outcome, Output, Other) | 77 |
| SDG indicator (`sdg_target`, e.g. 5.3.1) | 51 |
| Strategic Plan indicator (`sp_indicator`, e.g. 2.2) | 42 |

Three more facts about these records:
- **`unit` is empty for every code.** Units come from the data and the spec tables, not from RDM.
- **RDM's sector, domain and subdomain are not DW's folders.** They are UNICEF's thematic classes; for example, "Child protection and development", "Child Protection" and "Child marriage".
- **Dataflows are written differently.** unicefdata writes them bare (`PT_CM`); the pending list writes them in full (`UNICEF:WT(1.0)`).

## 3. Design

### 3.1 The plan: `010_metadata/run_plan.yml`

The plan holds all the wiring. Comment out a line or a block to turn that part off. Paths are relative to the repository root, so the file can move without edits. `register/`, `reference/` and `generated/` are found next to the plan file.

```yaml
# 01_dw_prep/010_metadata/run_plan.yml
code_root: 01_dw_prep/012_codes          # step paths are relative to this

sectors:
  gn:
    steps:
      - gn/01_gn_get_data_api.R
      - gn/02_gn_aggregate.R
    compare:                             # dw_run() logs and compares these itself
      - {output: dw_gn.csv, reference: canonical, by: [INDICATOR, REF_AREA, TIME_PERIOD, SEX]}

  cpd:
    setup: [cpd/0_cpd_dataflow.R]          # runs before any domain of cpd
    domains:
      cm:
        setup: [cpd/cm/00_cm_setup.R]      # keeps helix_codes: the scripts read their code by position
        indicators:                        # run order = list order
          - {code: PT_F_20-24_MRD_U15,     script: cpd/cm/PT_F_20-24_MRD_U15_dw.R,     output: CPD/cm/PT_F_20-24_MRD_U15.csv}
          - {code: PT_F_20-24_MRD_U18_PRJ, script: cpd/cm/PT_F_20-24_MRD_U18_PRJ_dw.R, output: CPD/cm/PT_F_20-24_MRD_U18_PRJ.csv}
          - {code: PT_F_20-24_MRD_U18_TND, script: cpd/cm/PT_F_20-24_MRD_U18_TND_dw.R, output: CPD/cm/PT_F_20-24_MRD_U18_TND.csv,
             needs: [PT_F_20-24_MRD_U18_PRJ]}
          # … the other ten
        finish: [cpd/cm/00_cm_assemble.R]
      pt:
        steps: [cpd/pt/00_run_pt.R]        # an existing conductor as a single step
```

The column lists and output paths above are placeholders; the pilot takes them from the code.

A node is a sector or a domain. It has up to five parts. The first four run in this order:

1. `setup`: runs whenever anything under the node runs.
2. `steps`: the node's own work (multi-indicator scripts, or an existing conductor).
3. `indicators`: per-indicator scripts, in list order.
   - `needs` names codes of the same node that must run first.
   - `output` is the file the script writes, relative to the working-data root (`dw_root("wrk")`).
4. `finish`: the assembly. It runs after a full run of the node, and only if no child node failed. It does not run after a single-indicator run (§3.6).
5. `compare` (optional): the outputs `dw_run()` logs and compares itself after the node has run.
   - Each entry has `output` (relative to the working-data root), `reference` (`canonical`, or a path), `by`, and optionally `numeric_value_cols`, `value_cols` and `tol`.
   - `dw_run()` also logs every per-indicator `output` itself, and compares it whenever the plan gives a reference.

An existing conductor can be a node's single step, so a sector moves over without a rewrite; its own `dw_log_*` calls keep working (§3.10).

A node may also say `selects: indicators`. Its `steps` then read `dw_run_indicators()` and keep only the codes asked for, so codes made by those steps can be selected one or several at a time. A node that does not say so can still be run whole, by sector or by domain (§3.14).

### 3.2 The register: a master per sector, and optional deep dives

**The layout.**

```
01_dw_prep/010_metadata/
  README.md                  # what lives here, who edits what, how to add an indicator
  run_plan.yml
  register/                  # edited by hand (or through an editor, §3.13)
    _schema.yml
    cpd.yml                  # cpd's master: its indicators, and how DW makes each one
    cpd/                     # cpd's deep dives, one per indicator, optional
      PT_F_20-24_MRD_U18.yml
      …
    ed.yml
    ed/
      …
  reference/                 # frozen copies of outside sources; each has a provenance note (source, date, SHA-256)
    cl_unicef_indicator.csv
    cl_unicef_indicator.provenance.md
    indicator_codes_pending.csv      # until the pilot retires it (D4)
    rdm_indicators.yml
    rdm_vocabulary.yml
  generated/                 # written only by dw_indicator_register(write = TRUE); never edited
    indicator_register.csv
    metadata_completeness.csv
    downstream_differences.csv
    register.schema.json     # for editors: field hints, allowed values, errors as you type
  ed_uis_unicef_ind.csv, pv/, …   # sector inputs: unchanged
```

The folders split files by who edits them and how they change:
- `register/` is edited by hand.
- `reference/` is refreshed by a script.
- `generated/` is written by the toolkit.

There is no `rbm/` folder: RBM fields describe each indicator, so they live in its deep dive. There is no `metadata/` folder either: inside `010_metadata` it would mean the same thing twice. The name is `register`, not `registry`, because in SDMX "the registry" is the structure server that the codelist comes from.

**Each field lives in exactly one file.** `_schema.yml` says which:
- **The master** holds what DW makes and how. That is the name, status, domain, label, the `production` fields, and the codes the sector uses as inputs. The run reads only the masters.
- **The deep dive** holds how the indicator is described and how it reports on results: the `metadata`, `rbm` and `flags` sections. It is optional. An indicator with no deep dive still runs, and the completeness report shows the gap.

**A sector master.**

```yaml
# register/wt.yml
owners:                              # who keeps this sector's register and its records in RDM
  database_manager: <team handle>
  unit_chief: <team handle>

defaults:                            # apply to every indicator unless it says otherwise
  production:
    dataflow: "UNICEF:WT(1.0)"
    output: dw_wt.csv                # relative to the working-data root
    source: {name: ILO}

uses: [DM_POP_TOT]                   # codes the sector reads as inputs (weights), not produces

indicators:
  WT_NEET:
    name: "Percentage of youth (aged 15-24 years) not in education, employment or training"
    status: pending                  # active | pending | retired
    requested_on: "2026-12-04"
    replaces: "WT_ADLS_15-19_ED_NEET"
    production:
      label: ~                       # only when the label written differs from the name
      unit: {measure: ~, multiplier: ~}
      source: {indicator: ~}         # name comes from defaults
      aggregation: {aggregable: ~, method: ~, weight: ~, universe: ~}
  WT_LAB_FRC_UNEMP:
    …
```

The `defaults` and production values above are placeholders; the prefill takes them from wt's spec table and the deposit. `DM_POP_TOT` is an example of an input code.

**A deep dive.**

```yaml
# register/cpd/PT_F_20-24_MRD_U18.yml
metadata:                            # reference metadata: published by RDM and the SDMX indicator profile
  definition: "Percentage of women (aged 20-24 years) married or in union before age 18"
  numerator: "Number of women aged 20-24 years married or in union before age 18"
  denominator: "Number of women aged 20-24 years"
  computation_method: >-
    Number of women aged 20-24 who were first married or in union before age 15
    (or before age 18) divided by the total number of women aged 20-24 in the
    population multiplied by 100
  custodian: "Division of Analysis, Planning & Monitoring, UNICEF"
  sector: "Child protection and development"
  domain: "Child Protection"
  subdomain: "Child marriage"

rbm:                                 # how the indicator reports on results
  sdg_target: "5.3.1"                # RDM's field name for the SDG indicator number
  sp_indicator: ~
  indicator_type: "Impact"           # Impact | Outcome | Output | Other

flags:
  is_sdg: true
  is_sowc: true
  is_countdown2030: false
  is_unicef_custodian: true
```

These are this code's RDM values, as unicefdata holds them.

The rules:
- **Names.** The sector comes from the master's file name. A deep dive's code comes from its file name, and the code must be in its sector's master. Every codelist code is a valid Windows file name: only `A–Z`, `a–z`, `0–9`, `_` and `-`, at most 46 characters, and no two codes differ only by case.
- **Field names.** Inside `metadata`, `rbm` and `flags`, fields keep RDM's machine names, so the comparison with RDM is field for field, with no mapping table. `_schema.yml` gives each field its plain label.
- **`~` means "not set".**
  - An unset field takes the default, if there is one. The defaults are merged field by field, recursively, and a `~` never erases one.
  - Otherwise the field stays empty, and the completeness report counts it.
  - Most fields may stay empty for now.
- **Types.** Every value is read with the type the schema gives it: a string, unless the schema says otherwise. That keeps `"1.10"`, `"2.2"`, `"012"` and `"Yes"` as written; R's `yaml` package would otherwise read them as 1.1, 2.2, 10 and TRUE. The prefill writes strings in quotes.
- **Labels.** `production.label` is either one string, or a map by sex (`{_T: …, F: …, M: …}`) when the labels differ by sex.
- **Codes in two sectors.** A code belongs to one sector's master. When a code moves, it moves between masters in one PR.
- **Retired codes.** A retired code keeps its entry, with `status: retired` and `replaced_by:`.
- **Pending codes.** A pending code's entry is its request: the proposed `name`, the dataflow, and `requested_on`, `replaces` and `note`, as in today's pending list. A finding says when a pending code has reached the codelist and can become `active`.

**The schema.**

```yaml
# register/_schema.yml
references:                          # frozen tables the check compares with, keyed by code
  codelist: {file: reference/cl_unicef_indicator.csv, key: INDICATOR}
  pending:  {file: reference/indicator_codes_pending.csv, key: INDICATOR}
  rdm:      {file: reference/rdm_indicators.yml, key: code}

enforcement:                         # warn (the default) or error, per kind of finding (§3.9)
  register_files:  warn
  required_fields: warn
  allowed_values:  warn
  codelist:        warn
  plan_register:   warn
  deposit:         warn
  after_export:    warn
  downstream:      warn
  script_scan:     warn
  generated:       warn

fields:
  name:                            {file: master, required: true, compare: codelist.INDICATOR_NAME, csv: NAME}
  status:                          {file: master, required: true, values: [active, pending, retired], csv: STATUS}
  domain:                          {file: master, required_if: sector_has_domains, csv: DOMAIN}
  owners.database_manager:         {file: master, scope: sector, required: true, label: "Database manager (team handle)", csv: DATABASE_MANAGER}
  owners.unit_chief:               {file: master, scope: sector, required: true, label: "Unit chief (team handle)", csv: UNIT_CHIEF}
  production.dataflow:             {file: master, required: true, csv: DATAFLOW}
  production.output:               {file: master, required: true, csv: OUTPUT}
  production.label:                {file: master, type: string_or_by_sex}
  production.unit.measure:         {file: master, expected: true, csv: UNIT_MEASURE}
  production.unit.multiplier:      {file: master, expected: true, csv: UNIT_MULTIPLIER}
  production.source.name:          {file: master, expected: true}
  production.aggregation.method:   {file: master, expected: true, compare: rdm.aggregation_method}
  metadata.definition:             {file: deep_dive, expected: true, compare: rdm.definition}
  # … the other metadata fields
  rbm.sdg_target:                  {file: deep_dive, expected: true, compare: rdm.sdg_target, csv: SDG_TARGET,
                                    label: "SDG indicator"}
  rbm.sp_indicator:                {file: deep_dive, expected: true, compare: rdm.sp_indicator, csv: SP_INDICATOR,
                                    label: "Strategic Plan indicator"}
  rbm.indicator_type:              {file: deep_dive, expected: true, compare: rdm.indicator_type, csv: INDICATOR_TYPE,
                                    values: [Impact, Outcome, Output, Other]}
  flags.is_sdg:                    {file: deep_dive, type: logical, compare: rdm.is_sdg}
  # … the other flags
```

Each field can have:
- `file`: `master` or `deep_dive`, and `scope: sector` for a field set once per sector (such as `owners`) rather than per indicator;
- a `label`;
- a `type`: `string` by default, or `logical`, `integer`, `date` or `string_or_by_sex`;
- `required`, `required_if` (a named condition, such as `sector_has_domains`) or `expected`;
- allowed `values`, or `values_from` (a list in `reference/`);
- `compare`: the published field it is copied to, as `<reference>.<column>`;
- `csv`: its column in `generated/indicator_register.csv`.

A missing `required` value is a warning (§3.9). A missing `expected` value is only counted. Neither stops a run, so teams fill the fields in over time.

The toolkit knows nothing about RDM or the pending list: a reference is any frozen table keyed by code, named in the schema. The toolkit's template schema has only the production fields; DW-Production's schema adds the metadata, RBM and flag fields.

**A broken schema stops; broken metadata warns.** A schema that names a reference or a column that does not exist, or that has an unknown key, stops the call with an envelope error (D18's one exception, JP, 18 Dec). Otherwise a wrong column would silently find zero differences. Everything about the metadata itself only warns.

**What `010_metadata` is the origin of.** The register is where these facts are kept and changed; RDM, the codelist and the SDMX indicator profile publish copies. A change is made in a register file and reviewed by the sector's owners, and only then reaches RDM and the codelist.

**Who carries it there (D16, JP, 18 Dec).** RDM's records are owned by the unit chiefs and database managers, the same people who own each sector's register. The register and RDM are therefore kept by one team, not two.
- `generated/downstream_differences.csv` is the hand-off list: every field where the register and a published copy differ, with each sector's rows going to that sector's owners.
- They bring RDM up to date, by hand for now.
- Whether RDM offers a write API, so that the update can be automated, is to be checked.

### 3.3 Prefill: seeding the register from what exists

A seed script in DW-Production gathers the values from the sources below into one table, one row per code. The table's columns are named by the schema's field paths (`production.unit.measure`, `rbm.sdg_target`, …). The toolkit's `dw_indicator_seed()` then writes the files.
- Nothing is invented.
- Every field the schema lists is written, as `~` where no source has a value, so each file shows its own gaps.
- **It fills in place.** In an existing file it replaces only `key: ~` lines, and never rewrites the file. Comments, layout and the teams' values are left byte for byte as they were. The seed can therefore run again as the sources improve.
- A seed report lists the source of every value it wrote, and every disagreement between sources.
- Each sector's owners review their master and deep dives in one PR.

| Field | Seeded from, in this order |
|---|---|
| which codes each sector has; `production.output` | the INDICATOR column of each deposited output |
| `domain` | the folders, and the plan |
| `name` | the codelist (pending codes: the pending list) |
| `production.label` | the spec tables (econ, spp, wt) and the label files (ed, pv); only where the label differs from the name; gn's stay empty, because its label file is keyed by the source's code |
| `production.dataflow` | the deposit's DATAFLOW column, then wt's `WT_DATAFLOW`, then unicefdata; always written in full (`UNICEF:PT_CM(1.0)`) |
| `production.unit.measure` | the spec tables (econ, spp, wt, pv), then the deposit when the indicator has one value there |
| `production.unit.multiplier` | the spec tables (econ, spp, wt), then the deposit when the indicator has one value there |
| `production.source`, `production.aggregation` | the spec tables (econ, spp, wt, pv, gn): `source`, `source_indicator`, `aggregable`, `method`, `weight` or `weight_key`, `universe` |
| `metadata` long texts | unicefdata's details file, never the main file's shortened texts |
| `metadata` short fields, `rbm`, `flags` | unicefdata's RDM records |
| `metadata.definition` for gn, where RDM has none | gn's spec table |
| hva's SDG, SP, numerator, denominator and data source | `hiv_indicator_reference_data.dta`, compared with RDM |
| pending entries | `indicator_codes_pending.csv` |
| `owners` | the team handles of each sector's database manager and unit chief |
| `uses` | weight codes named in the spec tables |

**When two sources disagree,** the seed uses the DW source for the master's fields, because those describe what DW actually does. It uses RDM for the deep dive's fields. Every disagreement goes into the seed report for the owners. Examples: a spec table's unit against the deposit's; hva's table against RDM's; a code found in two sectors' deposits, which the seed leaves in neither master until the owners decide.

After the seed, a refresh of `reference/` from unicefdata never rewrites a register file. It changes only what the differences table shows.

### 3.4 The generated tables

`dw_indicator_register()` reads `register/`, merges the defaults, converts every value to its schema type, and validates (§3.9). It returns one table. Only `dw_indicator_register(write = TRUE)` writes `generated/`; no other call does.

- **`indicator_register.csv`**: one row per indicator, sorted by code, with every field that has a `csv:` column, plus SECTOR and SOURCE_FILE. Long texts stay in the YAML. Stata reads the CSV with `import delimited`.
- **`metadata_completeness.csv`**: for each sector and field, the number of indicators and the share filled.
- **`downstream_differences.csv`**: one row per difference, with the columns INDICATOR, FIELD, TARGET (`codelist` or `rdm`), REGISTER_VALUE and TARGET_VALUE.
- **`register.schema.json`**: a JSON Schema made from `_schema.yml`, for editors (§3.13).

All are committed, written UTF-8 with LF line ends by a plain writer (not `dw_save`, which adds sidecars and can ask before overwriting). They are made from committed files only (the register and `reference/`), so they are deterministic and always cover the whole register. `plan`, `check` and DW-Production's `make validate` warn when a committed table is out of date, and give the call that rebuilds it.

What a PR then shows:
- a PR that adds an indicator shows its new CSV row, with its name;
- a PR that refreshes `reference/` shows what changed in the published copies.

DW-Production's `.gitattributes` marks `reference/**` as `-text`, as for `pv/` (#404), so that SHA-256 checks hold on Windows, and `generated/**` as `eol=lf`, so that the freshness check holds.

### 3.5 The calls

```r
dw_run()                                     # the whole plan
dw_run(sector = "gn")
dw_run(sector = "cpd", domain = "cm")
dw_run(indicator = "PT_F_20-24_MRD_U18_TND") # finds cpd/cm through the plan and the register
dw_run(sector = c("gn", "ed"))
dw_run(sector = "cpd", domain = c("cm", "fgm"))
dw_run(indicator = c("<code 1>", "<code 2>")) # some indicators (DW-Production #447, scope 4)
dw_run(sector = "gn", action = "load")       # read the deposited outputs, run nothing
dw_run(indicator = "ED_ANAR_L02", action = "load")
dw_run(action = "plan")                      # dry run: validate, list what would run
dw_run(sector = "cpd", action = "check")     # do scripts, deposit, plan and register agree? how complete is the metadata?
dw_run_indicators()                          # inside a step: the codes asked for, or NULL
dw_run_scope()                               # inside a step: list(sector, domain, indicator); NULL parts mean everything (§3.14)
dw_indicator_register(write = TRUE)          # rebuild generated/
dw_indicator_seed(data)                      # write the prefilled files; fills only `~` lines
dw_log_output(path, note)                    # inside a step: record an output
dw_log_compare(current, reference, by, ...)  # inside a step: record a comparison
```

The arguments of `dw_run()`:

| Argument | Default | Meaning |
|---|---|---|
| `sector`, `domain`, `indicator` | `NULL` | The selection; each takes one value or several, and `NULL` means everything. `domain` needs `sector`, unless `indicator` finds it. `dw_run()` never reads the selection from environment variables; the make targets turn them into arguments (§3.14). |
| `action` | `"export"` | `"export"`, `"load"`, `"plan"` or `"check"`. |
| `on_error` | `if (interactive()) "stop" else "continue"` | §3.8. |
| `plan` | the profile's `dw_run_plan`, else `<projectFolder>/run_plan.yml` | The plan file. DW-Production's profile sets `dw_run_plan` to `01_dw_prep/010_metadata/run_plan.yml`. |
| `strict` | `FALSE` | Treat every register finding as an error, for this call only (§3.9). |
| `log_file` | `NULL` | `NULL` derives `logs/dw_run_<branch>_<user>.txt`, a different name from the project conductor's `dw_run_log_…`, so both can run on one commit. A path overrides it; `FALSE` turns the log off. |
| `quit_on_failure` | `!interactive()` | Exit status 1 when an unattended run fails; RStudio is never closed; a nested `dw_run()` never quits. |
| `verbose`, `debug` | `NULL` | Resolved like every other toolkit function. |

The full signatures of the log helpers are in §3.10.

### 3.6 What runs, level by level

| Selection | Runs |
|---|---|
| whole | every sector in the plan, in order |
| sector | its `setup`, `steps` and `indicators`, then each domain in order, then its `finish` (if no child failed), then its `compare` |
| domain | the sector's `setup`, then the domain's `setup`, `steps`, `indicators`, `finish` and `compare` |
| an indicator with its own script | the `setup` of its sector and domain, the scripts of its `needs` (recursively), then its own script; no `finish` |
| an indicator made by a shared step | the sector's `setup`, then the `setup` and `steps` of its node, with `dw_run_indicators()` set to the code; no `finish` |

Three notes:
- **A single-indicator run returns the fresh rows.** It reads them straight from the file just written (cm: the script's `output`), not through `dw_use()`, which in reviewer mode would return the canonical copy. The message says where the file is.
- **What `dw_run_indicators()` returns.** It gives the selected codes to the steps; a step that supports it keeps only those rows. A node says in the plan that its steps do this (`selects: indicators`). Selecting codes that a node's shared steps make, when the node does not say so, stops the run at the start with a clear message, rather than silently making everything (§3.14, DW-Production #447). Several codes are run node by node: each node's `setup` runs once, then the scripts of its selected codes (each `needs` once), or its shared steps once with all of its selected codes.
- **After a single-indicator run, only the selected codes are checked.** Otherwise the node's other codes would warn "not produced".

### 3.7 Actions

- **`export`** runs what §3.6 selects. Writes go where `dw_mode` sends them; the run keeps records and gives a verdict.
- **`load`** runs nothing. It reads each selected indicator's `output` with `dw_use()`, keeps the selected codes (all of a node's codes when a node is selected), and returns one data frame (`dplyr::bind_rows`). It makes no writes. `dw_use()` reads whole files, so `cols =` is the way to keep a large load small.
- **`plan`** is the dry run. It validates (§3.9) and prints the steps the same call would run with `export`, in order. It returns them invisibly as a data frame.
- **`check`** runs nothing, reads the deposit and writes nothing (§3.11).

`dw_run()` never changes `dw_mode`. Re-running without touching the deposit is reviewer mode.

### 3.8 Safety rules

- **Before anything runs:**
  - It checks that the profile is loaded (`projectFolder`).
  - It checks that the checkout has not moved since the profile was sourced (`repoBranch`/`repoCommit` against `.dw_git_info()`). A profile that sets neither, such as the scaffolder's, gets a note and the check is skipped.
  - It validates the plan and the schema. A plan error or a broken schema stops the run at the start, not halfway. Register findings only warn (§3.9).
- **Producer mode and single-indicator runs:**
  - An indicator **with its own script** may be exported. Its script writes only its own file, and that file is complete. `dw_run()` logs that file itself. The verdict says that the domain file was not reassembled, and gives the call that does it (`dw_run(sector = "cpd", domain = "cm")`).
  - An indicator **made by a shared step** is refused, with an envelope error. The filtered step would write a partial sector file into the canonical deposit. The error suggests reviewer mode, `action = "load"`, or a run of the whole node.
- **`on_error = "stop"`** (the default in RStudio) logs the error, then raises it again. RStudio shows it, `traceback()` works, and the objects are still in the session for debugging.
- **`on_error = "continue"`** (the default when unattended) writes the error and its call stack into the log, ends that node (later steps of the node depend on it), and goes on with the next domain or sector. The verdict says errors.
- **The run state is always cleared.** `on.exit()` clears the indicator selection, the log connection and the `log_message()` binding, whether the run ends normally or on an error. A later manual `source()` of a shared step therefore never inherits a selection and writes a partial file.
- **Steps run in the global environment**, as the project conductor and the sector conductors do today, so the objects one step makes are there for the next. One environment per sector is a candidate after the pilot (§7).

### 3.9 Validation (`action = "plan"`, before every run, and in DW-Production's `make validate`)

**What stops a run, and what only warns.**
- **Problems that stop it:** only those that make a run impossible, or put the deposit at risk:
  - the plan rules below;
  - a broken schema (§3.2);
  - a moved checkout;
  - the producer-mode rule (§3.8);
  - a selection the plan cannot run (§3.14).
- **Everything about the register is a warning, for now (D18).**
  - Each warning names its kind of finding, so the kind can be made strict later in `_schema.yml` (`enforcement:`), or for one call with `strict = TRUE`.
  - The run's summary gives the number of warnings of each kind, beside the verdict, without changing the verdict.
  - With `strict = TRUE` on an `export`, a finding made after the writes (`after_export`) sets the verdict to errors and, unattended, the exit status to 1.

**The plan (stops the run):**
- every step and script file exists;
- every step is `.R` (a `.do` is refused in v1);
- no two siblings share a name (`wt` may be both a sector and a cpd domain);
- every `needs` code is in the same node, comes earlier in the list, and has no cycle;
- every `compare` entry names an output and a reference;
- the selection can be run: every selected sector and domain is in the plan, and every selected code is either a per-indicator script or made by the steps of a node with `selects: indicators` (§3.14). The message names the node and offers the calls that do work: the whole node, or `action = "load"`.

**The findings, by kind (warnings):**

| Kind | Finding |
|---|---|
| `register_files` | a file that does not parse (skipped, with its file and line; its codes count as unregistered); a deep dive whose code is not in its sector's master; a code in two masters (counted as unregistered until one is removed) |
| `required_fields` | a `required` field unset after the defaults are merged |
| `allowed_values` | a value outside the schema's `values` or `values_from`, or one that cannot take its `type` |
| `codelist` | an `active` code that is not in the codelist; a `pending` code with no `name`; a `pending` code that is now in the codelist and can become `active`; a pending-list code that is not `pending` in the register (during the pilot) |
| `plan_register` | a code the plan lists under another sector or domain than the register; an `active` code in no node of the plan; one output file written by two nodes (many indicators may share a file, but two nodes never write the same one); a `domain` that is not in the plan. For running, the plan wins. |
| `deposit` | `check` only: a published code that is not registered; an `active` code that is not published; a `retired` code that is still published |
| `after_export` | after an export, for the codes the run selected: a code produced but not registered; an `active` code not produced; a code produced while `retired` |
| `downstream` | a field that differs from its `compare` reference; a reference value that ends in "..." (a cut text) |
| `script_scan` | `check` only: §3.11, item 1 |
| `generated` | a committed generated table that is out of date |

This control means the register cannot go stale unnoticed: every run shows where the register and what DW produces have drifted apart. Today only ed, econ, spp and wt check their codes before writing; this check covers every sector that `dw_run()` runs.

### 3.10 Console, log, records, verdict

- **Lines.** `▶️ Running <step>`, `✅ Completed <step> | Duration` and `❌ Error in <step> | Message`, each with `[timestamp] `, printed with `message()` and written to the log. The icons are written as `\u` escapes, and they mean what "Reading the console" says they mean. A domain gets a heading line; the run gets 🚀 at the start.
- **`log_message()`.** While a run is on, it binds its own in the global environment, whatever is there, and puts back what was there at the end. Existing scripts that call it then write into the run log. A project conductor that has ended leaves its `log_message()` in the session, writing to a log it closed; R gives that log's connection number to the next file opened, so its lines would land in another file, or the step would fail with "invalid connection".
- **Nesting.** A `dw_run()` called inside a step reuses the open log, adds to the same records, gives no verdict of its own, and never quits.
- **The records move into the toolkit (PR 1).**
  - **The helpers.** The toolkit's helpers are `dw_log_output(path, note = "")` and `dw_log_compare(current, reference, by, numeric_value_cols = NULL, value_cols = NULL, tol = 1e-5, label = NULL)`. They have the same names, arguments and behaviour as DW-Production's (profile lines 749 and 794 at dev 4afab04), plus `verbose` and `debug`.
  - **Two additions to `dw_log_compare()`.** It refuses a missing `by` column or non-unique keys, and records the comparison as unverified (#455). It also takes `indicators = NULL` and `indicator_col = "INDICATOR"`: when `indicators` is given, both sides are filtered to those codes before comparing, so a partial run does not report the codes it skipped as removed (DW-Production #447, point 3). A missing `indicator_col` on either side makes the comparison unverified. The record says how many codes it covered. With the defaults, it behaves as today.
  - **Inside a run,** they record into `dw_run()`'s run state, per sector and domain.
  - **Mirroring, for the transition.** They also append to the four legacy globals (`dw_created_files`, `dw_compare_log`, `dw_repro_problems`, `dw_output_records`) when those exist. The project conductor's verdict and `dw_run_summary()` therefore keep working, before and after the profile's copies are deleted. The mirroring is removed once `dw_run_summary` moves into the toolkit (§6, step 4).
  - **Outside a run,** they print their result, and fill the globals, as today.
- **The verdict**, per node and for the run, is one of four, with today's wording:
  - **errors:** a step failed;
  - **differs:** a comparison found added, removed or changed rows;
  - **unverified:** a comparison could not be made, **or the node logged an output that it did not compare, or the node ran and logged no output at all**;
  - **clean:** every output was logged and compared, and none differs (D24).

  An output counts as compared when a comparison of its node read that file, or tried to and could not (already a problem), or compared a data frame under the file's name as its `label`. A per-indicator output also counts when its node's assembled file, an output of the node's `compare:` block, was compared on the run: its rows are in that file. The comparison's file is kept in the run state only, so the legacy globals keep DW-Production's records as they are.

  An output logged with `dw_log_output(compare = FALSE)` is not compared on purpose, such as an input table or a diagnostics table; its `note`, which is then required, says why. It does not count against its node, and every run summary lists it with its note. A node must still compare at least one output to be clean, and a path that is also logged without `compare = FALSE` counts as an ordinary output (D25). The flag is kept in the run state only.

  A node that logs nothing, or compares nothing, can no longer be called clean. The `compare:` block and the automatic logging of per-indicator outputs (§3.1) give such a node a way to be verified.
- **JSON summary.** When one sector ran and the profile defines `dw_run_summary()`, it is called, as today. It reads the mirrored globals. Once the records are per node, `dw_run_summary` can move into the toolkit and write one JSON per sector for any run (§6, step 4).
- **The return value.** `dw_run()` returns, invisibly, a list with:
  - the steps, with their status and duration;
  - the records and the verdict for each node;
  - the warning counts by kind;
  - the overall verdict;
  - for a single-indicator run, the fresh rows.

### 3.11 `action = "check"`: do code, deposit, plan and register agree, and how complete is the metadata?

`plan` answers "what would this call run?"; `check` answers whether the scripts, the deposit, the plan, the register and the published copies tell the same story.
- It runs nothing and writes nothing.
- It works on the same selection as any call (whole, sector, domain, indicator).
- It prints a summary for each sector.
- It returns the full report invisibly, as a data frame with one row per finding and its kind.

The five checks:

1. **Scripts against the register** (static, a heuristic). It scans the selected steps and scripts for string literals that are codes in the codelist or the register, or that look like codes (upper-case segments joined by `_`, such as `PT_F_20-24_MRD_U15`). It reports:
   - a code a script names that the sector's master neither registers nor lists in `uses`;
   - a code registered under another sector or domain;
   - a code-shaped literal that is in neither the codelist nor the register.

   The report says what the scan cannot see: codes built at run time, or read from a mapping file or the source data. ed, for example, maps UIS codes through `ed_uis_unicef_ind.csv`.
2. **The deposit against the register.** This is the reliable check of what is published now. It reads each selected node's outputs from the canonical deposit and compares their INDICATOR values with the register (`deposit` findings).
3. **The register against the plan** (`plan_register` findings).
4. **Completeness.** For each sector, and for each section (the master's fields, `metadata`, `rbm`, `flags`), it reports:
   - the number of indicators;
   - the share with each field filled;
   - the codes with no deep dive;
   - the codes missing a `required` field (a warning);
   - the codes missing an `expected` field (counted only).
5. **Differences from the published copies** (`downstream` findings): for the selection, counted per sector. The committed table in `generated/` always covers the whole register, and only `dw_indicator_register(write = TRUE)` rewrites it.

Each finding is a warning or an error, as `enforcement:` says; for now, all are warnings. With `strict = TRUE`, every finding is an error: `check` stops, and for an unattended run or a CI step that means exit status 1.

### 3.12 Later, not in the first five PRs

- **A three-way reconciliation.** It compares a value with the reference it was last reconciled against, taken from the git history of `reference/`. That tells a change made in the register, which is to be published, from a change made in RDM directly, which is to be brought back.
- **SDMX attribute defaults read from the register.** Scripts would read unit, unit multiplier and data source from the register instead of setting them in code, and the spec tables would read their labels, units, sources and aggregation from it. Until then, the register and the spec tables both hold these, and the check warns where they differ.
- **The hand-off to RDM in RDM's own format**, once D16 is settled.
- **The Strategic Plan results framework in `reference/`**, to validate `sp_indicator`.
- **Editing, stages 2 and 3** (§3.13).
- **Run folders, nutrition's model** (DW-Production #447). A partial run builds into `runs/<build_id>/`, reads the files it did not build from their promoted copies, and promotes one file at a time.

### 3.13 Editing the register

The YAML files stay the source whatever the editor, every change is a PR, and the sector's owners review it. Editing improves in three stages:

1. **Now, with no infrastructure.** `generated/register.schema.json` is referenced at the top of each register file. Editing a file in VS Code, or in GitHub's browser editor (press `.` on the repository), then gives:
   - field hints;
   - dropdowns of allowed values;
   - errors as you type.

   Whether the YAML extension works in the browser editor is to be checked.
2. **Next: a browsable view.** DW-Production's handbook gets a page per sector and per indicator, made from the register. Each page shows the completeness and the differences from RDM, and has an "Edit" link that opens the file on GitHub, so an edit becomes a PR.

   To check first: DW-Production is private, and a private Pages site needs GitHub Enterprise Cloud on the organization. A public site would publish the register.
3. **Later, if teams want forms: a git-based content editor** that writes the YAML files through PRs (candidates to vet: Pages CMS, Decap or Sveltia). Each needs a GitHub App or a login server, so it needs vetting and the organization's approval first.

### 3.14 Run scope: how `dw_run()` answers DW-Production #447

DW-Production #447 ("Conductor contract: let a run cover one domain, some indicators or one indicator", 18 Dec) proposes one scope selector for every sector. It asks the same question as this plan, from the conductors' side. `dw_run()` is the toolkit's implementation of it, so the two become one design (D23, JP, 18 Dec). DW-Production #447 stays DW-Production's list of requirements, and this plan is checked against it.

**The five scopes.**

| #447's scope | Today | With `dw_run()` |
|---|---|---|
| 1. Whole run | `make run` | `dw_run()` |
| 2. One sector | `make run-sector SECTOR=<code>` | `dw_run(sector = "<code>")` |
| 3. One domain | `nt_build_groups <- c("iod")`, nutrition only | `dw_run(sector = "nt", domain = "iod")`, for any sector whose plan has `domains:` |
| 4. Some indicators | nowhere | `dw_run(indicator = c(…))` |
| 5. One indicator | nowhere | `dw_run(indicator = "<code>")` |

**#447's four points.**
1. **One way to ask.**
   - #447 sets the scope with `make run-sector SECTOR=<code> DOMAINS=<d1,d2> INDICATORS=<i1,i2>`, or the variables `DW_SCOPE_DOMAINS` and `DW_SCOPE_INDICATORS`; an empty value means everything. That stays the interface for people.
   - After the pilot, the make target passes them to `dw_run()` as arguments. `dw_run()` itself never reads environment variables, so a call in RStudio always runs what it says.
   - **The bridge, for conductors that adopt #447 before `dw_run()`:** `dw_run_scope()` returns `list(sector, domain, indicator)`. Inside a `dw_run()` call it returns that call's selection. Outside one, it reads `DW_SCOPE_DOMAINS` and `DW_SCOPE_INDICATORS` (comma-separated; empty means `NULL`), and the first time it does so in a session, it says so in a message. A conductor written against `dw_run_scope()` then works unchanged when it becomes a node's step.
   - The name: #447 suggests a profile object `dw_scope`. In DW-Production the toolkit's files are sourced into the global environment, where a profile object and a toolkit function share one namespace. One accessor, `dw_run_scope()`, avoids two copies of the same state.
2. **Each conductor says what it supports.** In the plan, a node supports scope 3 by having `domains:`, and scopes 4–5 for its per-indicator scripts, or for its shared steps when it says `selects: indicators` (§3.1). A selection the plan cannot run stops at the start, with a message that names the node (§3.9), as #447 asks. Under #447 alone, a conductor that does not support a scope it is given stops itself, with the same kind of message.
3. **Comparison covers only what was run.**
   - `dw_log_compare()` takes `indicators` and `indicator_col` (§3.10, PR 1). A conductor passes `indicators = dw_run_scope()$indicator`; `dw_run()` passes the selected codes for its `compare:` blocks.
   - A domain run compares the domain's own outputs; the plan rule that two nodes never write one file keeps those to the domain.
   - A missing `indicator_col` makes the comparison unverified, never silently whole. #447's question "Is `INDICATOR` the column that identifies an indicator in every output?" sets that argument's default, and a sector with another column names it in its `compare:` entries.
4. **A partial run never replaces a full deliverable.**
   - In producer mode, a code made by a shared step is refused (§3.8, D5).
   - A per-indicator script writes only its own complete file.
   - A domain writes only its own outputs.
   - Nutrition's model, which builds into `runs/<build_id>/` and promotes one file at a time, is a later option (§3.12).

**#447's questions for each database manager feed the plan.** A sector's "domain" becomes its `domains:` in the plan. The identifying column sets `indicator_col`. The steps that always run go in the sector's `setup`; those a domain can skip go in the domain's node.

**Sectors adopt it at their own pace,** as #447 says: a sector whose plan has no `domains:` and no `selects:` runs at scopes 1–2, and every other selection stops with a clear message.

## 4. Decisions

**JP** marks a decision he has made; the rest are proposals, agreed when the build starts unless he says otherwise.

| # | Question | Decision | Why |
|---|---|---|---|
| D1 | Name | `dw_run()` | Toolkit names are verbs, and it joins the `dw_run_*` family of `dw_run_summary`. |
| D2 | Register format | YAML for people, plus generated, committed tables. A master per sector, with what DW makes and how; an optional deep dive per indicator, with how it is described and reports on results; each field in exactly one of the two (**JP, 18 Dec**) | The sector at a glance in one file; the long texts per indicator; small PRs and reviews. |
| D3 | Names and labels | The register holds `name`; the codelist is a published copy, and differences are reported. `production.label` holds the label DW writes when it differs from the name, as one string or by sex | DW's output labels differ from the codelist on purpose (§2.3). |
| D4 | The pending list | It becomes a reference; the register takes its columns; `dw_check_indicator_codes()` reads the register after the pilot, and the pending list is then deleted | That function is DW-Production code used by several sectors; change it in DW-Production's thread. |
| D5 | Single-indicator export in producer mode | Allowed for an indicator with its own script, which `dw_run()` logs itself; refused for one made by a shared step | Its own script writes a complete file; a filtered shared step writes a partial one. |
| D6 | `finish` on a single-indicator run | Skipped; the fresh rows are returned, read from the file just written | Running it would assemble one fresh indicator with stale ones. |
| D7 | A failed step | `on_error`: stop in RStudio, continue unattended; the run state is always cleared on exit | Debugging needs the error and the objects at hand; nothing must leak into a later manual run. |
| D8 | Records | `dw_log_output` and `dw_log_compare` move into the toolkit first (PR 1), mirroring the legacy globals during the transition; a node with no output logged, or nothing compared, is unverified (made exact by D24: every output compared) | Closes the false clean, and keeps the project conductor and `dw_run_summary` working through the pilot. |
| D9 | Stata (`.do`) steps | Not in v1 | The pipeline runs none. |
| D10 | Where the plan lives | `01_dw_prep/010_metadata/run_plan.yml` (**JP, 18 Dec**); paths relative to the repository root; the profile's `dw_run_plan` points to it | Everything about indicators and the run in one folder. |
| D11 | RBM fields | RDM's own: `sdg_target`, `sp_indicator`, `indicator_type`, and the flags; all optional (`expected`) for now (**JP, 18 Dec**) | They already exist in RDM; new names would need a mapping; making them required can come later, through the schema. |
| D12 | Dry run and check | Two actions: `plan` and `check` (**JP, 18 Dec**) | Different questions; `check` reads the deposit, `plan` does not. |
| D13 | Folder layout | `register/`, `reference/` and `generated/` under `010_metadata`, plus a README; no `rbm/` or `metadata/` | Split by who edits a file and how it changes. |
| D14 | What the register is | The origin of the production fields, the reference metadata and RBM; RDM and the codelist publish copies; prefilled from what exists (**JP, 18 Dec**) | Teams see, understand and maintain their indicators' metadata in one place. |
| D15 | Field names | RDM's machine names inside `metadata`, `rbm` and `flags`; DW's own fields in the master, with `production` nested into `unit`, `source` and `aggregation` (**JP, 18 Dec**, the nesting) | A field-for-field comparison with RDM; structure that says what each field is about. |
| D16 | How changes reach RDM and the codelist | RDM's records are owned by the unit chiefs and database managers (**JP, 18 Dec**), who also own the register; each master names them in `owners`. They update RDM from `downstream_differences.csv`, by hand for now; a write API is to be checked | One team keeps both copies, so the register can be the origin without a second set of owners. |
| D17 | What is built first | Five PRs, in order (§5); the three-way reconciliation, attribute defaults and editing stages 2–3 later (**JP, 18 Dec**) | Each PR reviewable on its own; PRs 1–2 do not depend on the register's design. |
| D18 | How strict, for now | Gradual: blanks allowed; every register finding warns and never stops a run; `enforcement:` tightens one kind at a time; `strict = TRUE` for one call. One exception: a broken schema stops (**JP, 18 Dec**) | Teams adopt it without the pipeline breaking; a broken schema would otherwise hide every difference. |
| D19 | Who writes the prefilled files | `dw_indicator_seed()`, from one table; DW-Production's seed script builds the table. It fills only `~` lines, in place | One tested writer; rerunning it never undoes a team's edits. |
| D20 | Units | From the spec tables first, then the deposit (**JP, 18 Dec**) | The spec tables are what the code uses. |
| D21 | Editing | Three stages: a JSON Schema for editors now; a browsable view with edit links next; a vetted content editor later, if teams want forms (**JP, 18 Dec**) | No infrastructure or security review needed to start. |
| D22 | Documentation | Two threads (**JP, 19 Dec**, amending his decision of 18 Dec). A code PR carries its help pages, its NEWS entry, the generated tables, and only the handbook edits that keep the book true to the code: a renamed argument, a changed default, a function removed. Its description names the chapters and sections the change affects. A documentation thread writes the chapters and their sections, in PRs of its own, once the code they describe is in `develop`. The two Part III chapters stay (**JP, 18 Dec**): "Running the pipeline with `dw_run()`" and "The indicator register", first drafted in #465 and #466; "Prefilling the register" and "Checking the register" follow PRs 4 and 5. The README for `010_metadata` (`templates/metadata/README.md`), written for the owners, is documentation: PR 3 adds it, and the documentation thread keeps it. DW-Production's handbook pages stay in DW-Production's thread | Documentation no longer waits on code, and code PRs are smaller to review. What the checks test (help pages, NEWS, generated tables) stays with the code, so only prose can lag, and only until the documentation thread's next PR. |
| D23 | Run scope (DW-Production #447) | `dw_run()` implements #447's five scopes. The make variables become `dw_run()` arguments; `dw_run_scope()` is the one accessor, and outside a run it reads `DW_SCOPE_*` for conductors; an unsupported selection stops with a clear message; `dw_log_compare(indicators =)` limits a comparison to what ran (§3.14) (**JP, 18 Dec**) | Two designs for one question would leave the sectors with two contracts. |
| D24 | When a node is clean | Every output the node logged was compared, and none differs; a per-indicator output counts when its node's assembled file was compared (§3.10) (**JP, 19 Dec**) | §3.10 said both "compared nothing is unverified" and "every output compared". Under the first, a node with two outputs and one comparison printed "all outputs reproduce the canonical reference". |
| D25 | Files not compared on purpose | `dw_log_output(path, note, compare = FALSE)`: the note is required and says why; such a file does not count against its node, every run summary lists it with its note, and a node must still compare at least one output to be clean (§3.10) (**JP, 19 Dec**) | DW-Production's trial of PR 1: pv logs four outputs and compares only its upload file; the other three are an input table, a disaggregation table and a diagnostics table. Under D24 alone, pv would be unverified over files nobody meant to compare. |

## 5. The toolkit work: five PRs into `develop`

Every PR follows the toolkit's house rules, which its checks enforce:
- **Package files:** a row in `r/R/README.md` ("What each file needs") for each new file, with its `.deps_calls` entry (`test-vendored-file-deps.R`).
- **Public surface:**
  - `conformance/fixtures/expected/api_surface.json` rewritten (`python tools/api_surface.py --write`);
  - every new function named in `README.md` (`tools/check_names.py`);
  - `verbose = NULL` and `debug = NULL` on every export;
  - errors and warnings in the `[cso_toolkit.<fn>]` envelope.
- **Parity and coverage:**
  - Python and Stata registered as gaps for each new function;
  - coverage notes in `book/_data/coverage.json`, owned by "Profiles and the mode switch".
- **R help pages:** full roxygen documentation for every export (title, description, every argument, return value, a runnable example in a temporary folder, cross-references), with the man pages and `NAMESPACE` regenerated by roxygen2 and committed.
- **Handbook:** only the edits that keep the book true to the code: a renamed argument, a changed default, a function removed (D22). New chapters and sections come from the documentation thread (see "Documentation"). The book renders with no warnings.
- **Docs impact:** the PR description lists the chapters and sections the change affects, and what in each is now out of date, for the documentation thread.
- **Generated docs:** `sh tools/docs-tables`, and a parity certificate (`sh tools/certify --record`).
- **NEWS:** an "Added" entry.
- **Done means:**
  - the new tests and the full R suite pass;
  - `sh tools/check` passes;
  - the book renders with no warnings;
  - commits are atomic;
  - nothing is pushed without JP.

1. **PR 1: `dw_log`** (`r/R/dw_log.R`).
   - **Port.** `dw_log_output()` and `dw_log_compare()` are ported from DW-Production's profile (lines 749–877 at dev 4afab04), with the full signatures in §3.10.
   - **Scope (#447, point 3).** `dw_log_compare()` takes `indicators = NULL` and `indicator_col = "INDICATOR"`, so that the signature DW-Production vendors does not change again in PR 2.
   - **Run state survives re-sourcing.** In DW-Production the files are sourced into the global environment, and the step scripts of econ, gn, spp and wt source the profile again mid-run, unguarded (pv's only when it is not loaded: `00_pv_setup.R:21`). The run state is created only if it is absent.
   - **Records.** They write to the run state when a run is on, and mirror into the four legacy globals in the global environment when those exist, so the project conductor's reset and collect keeps working.
   - **Keys (#455).** Unlike the profile's copy, `dw_log_compare()` refuses to compare when a `by` column is missing from either frame or the keys are not unique, and records the comparison as unverified. `dw_compare()` itself is fixed in #455's own PR.
   - **Tests.** They are tested against the profile's current behaviour: the same inputs give the same records and the same counts. The tests also cover a missing output, an unverifiable comparison, the mirrored globals, and calls outside a run.
   - **Handbook.** In "Profiles and the mode switch", the subsection "What a run records, and how it ends" says the helpers are now toolkit functions with the same names and arguments, that they keep filling the profile's globals during the move, and that a consumer can delete its own copies once it has vendored this version.
   - **Why first:** it stands alone, it is on the pilot's critical path, and it removes the risk named in §7.
2. **PR 2: the `dw_run()` core** (`r/R/dw_run.R`). It covers:
   - the plan reader and the plan rules;
   - selection of nodes and of codes the plan lists, one or several at a time, with `selects: indicators`, and the stop for a selection the plan cannot run;
   - `dw_run_indicators()` and `dw_run_scope()`, with the `DW_SCOPE_*` bridge for conductors (§3.14);
   - the executor, with `on_error` and the on-exit cleanup;
   - logging and the verdict, with "no output" and "an output not compared" as unverified (D24);
   - the `compare:` block, and the automatic logging of per-indicator outputs;
   - `export`, `plan` and `load`;
   - nesting, and the stale-profile check;
   - the `run_plan.yml` template (`templates/metadata/run_plan.yml`);
   - the handbook: the first draft of the new chapter "Running the pipeline with `dw_run()`", written before D22 was amended (see "Documentation").

   It needs no register: a code that only a shared step makes is selectable once PR 3 lands.
3. **PR 3: the register** (`r/R/dw_indicator_register.R`). It covers:
   - the schema reader, with its own errors;
   - the masters, deep dives and defaults (the NULL-skipping merge);
   - types;
   - `enforcement:` and `strict`, and the findings by kind;
   - `dw_indicator_register()` and the generated tables, including `register.schema.json`;
   - the plan-against-register rules;
   - selection of shared-step indicators, and the producer-mode refusal;
   - the templates (`templates/metadata/register/`), and `templates/metadata/README.md`, the README for the folder (see "Documentation");
   - the handbook: the first draft of the new chapter "The indicator register", written before D22 was amended (see "Documentation").
4. **PR 4: `dw_indicator_seed()`.** It writes new files with every schema field, fills `~` lines in place in existing ones, and writes a seed report. A test proves that every line it did not fill is unchanged, byte for byte. Its handbook section, "Prefilling the register" in "The indicator register", comes from the documentation thread once PR 4 has merged.
5. **PR 5: `check`.** It covers the deposit, completeness and differences, the after-export findings, and the script scan with `uses`. Its handbook section, "Checking the register" in "The indicator register", comes from the documentation thread once PR 5 has merged.

### Documentation

Two threads share the documentation (D22, amended on 19 Dec). A code PR carries the help pages, the NEWS entry, the generated tables, and only the handbook edits that keep the book true; its description lists the chapters and sections it affects. The documentation thread writes the chapters and sections below, in PRs of its own, once the code they describe is in `develop`. Both follow the handbook's house rules: each fact has one home; no language coverage in prose (the generated badges show it); chapters referred to by title; `aliases:` kept when a page moves.

**Two new chapters in Part III**, after "Profiles and the mode switch":

| Chapter | Written for | Sections, and the code each describes |
|---|---|---|
| "Running the pipeline with `dw_run()`" | developers of a consumer repository | PR 2 (first draft in #465): why one function for every level; the plan file (`run_plan.yml`, nodes and their five parts); the calls at each level; the four actions; single-indicator runs; `on_error`; the console, the log and the verdicts; moving a sector from its sector conductor to `dw_run()` |
| "The indicator register" | developers, and the owners who keep the files | PR 3 (first draft in #466): why a register; the folders; the sector master and the deep dive; the schema (types, defaults, `required` and `expected`, `compare`); the generated tables; warnings, `enforcement:` and `strict`; editing with the JSON Schema. Written by the documentation thread once PRs 4 and 5 merge: PR 4, "Prefilling the register"; PR 5, "Checking the register" (the findings by kind, completeness, differences, how to tighten a rule) |

**The existing chapters.** "Wiring the run" in "Profiles and the mode switch" keeps explaining the layers (project profile, project conductor, sector conductors, step scripts), and points to the new chapter for `dw_run()`. After the pilot, its parts about `run_r()` shrink to that pointer. "What a run records" moves to the new chapter in PR 2, with an alias, so that it has one home.

**`templates/metadata/README.md`** (PR 3) is the README a consumer copies into `010_metadata`. PR 3 adds it; from then on the documentation thread keeps it, including its parts for PRs 4 and 5. It is written for the database managers and unit chiefs:
- what each folder holds, and who edits what;
- how to add an indicator, and how to retire or rename one;
- how to fill in a deep dive;
- how to read the completeness and differences tables;
- how to bring RDM up to date from the differences;
- what each kind of warning means, and what to do about it.

**DW-Production's handbook** (in DW-Production's thread, during the pilot):
- its chapter 103 section "The project conductor and the sector conductors" is updated once `dw_run()` replaces the project conductor's `run_r()` lines;
- a new page for the owners, "Keeping your sector's register", points to the README and the toolkit chapter, with DW-Production's own sectors, owners and examples;
- the browsable pages of editing stage 2 (§3.13) come later.

## 6. Order of work

1. **This plan.** D16 can stay open while building; #462 matches it.
2. **The five toolkit PRs (R),** in order, each reviewed and merged into `develop`. Not released yet.
3. **The DW-Production pilot,** in DW-Production's thread, on a branch with the toolkit vendored from `develop`, with the new files added to the manifest's `vendored:` list:
   1. **After PR 1:** vendor it (a new file, `00_functions/R/dw_log.R`, and its manifest entry). In the same commit, delete the profile's own `dw_log_output` and `dw_log_compare`: the split test would not catch a profile copy left behind, and it would override the toolkit's. The project conductor and `dw_run_summary` keep their verdicts through the mirrored globals; check that on one sector, in reviewer mode. Expect "unverified" where a comparison used a missing or duplicated key (#455).
   2. **After PR 2:** write `run_plan.yml` for gn and cpd.
      - gn gets a `compare:` block for `dw_gn.csv`.
      - For cm, split `00_run_cm.R` into a setup step (which keeps `helix_codes`) and an assembly step (`finish`), and list the 13 scripts, with their outputs, in today's run order.
      - Run the project conductor and `dw_run()` in reviewer mode on the same commit, and compare: same outputs, byte for byte, and the same verdict. Expect honest differences where a node compared nothing; those now show unverified.
   3. **After PRs 3–4:**
      - freeze `reference/` (the codelist and its provenance note, the pending list, and `rdm_indicators.yml` and `rdm_vocabulary.yml` from unicefdata, long texts from its details file);
      - add the `.gitattributes` rules;
      - seed `register/`, with one PR per sector for its owners;
      - generate and commit `generated/`.
   4. **After PR 5:** run `check` for every sector, and send each sector's owners their completeness and differences.
   5. **Only then** replace the project conductor's `run_r()` lines with `dw_run()`, and the `make run-sector` target with `dw_run(sector, domain, indicator)`, taking `SECTOR`, `DOMAINS` and `INDICATORS` (#447). Update DW-Production's chapter 103 on the conductors, and add its page for the owners (§5, "Documentation").
   6. **After the pilot,** `dw_check_indicator_codes()` reads the register, and `indicator_codes_pending.csv` is deleted.
4. **Move `dw_run_summary` into the toolkit,** so the JSON summary is written per sector for any run, and remove the mirroring.
5. **Python, then Stata,** with the same plan and register files. Stata reads the generated CSV.
6. **Release** with the next minor version, after the pilot.
7. **Check whether RDM offers a write API (D16);** until then the owners update RDM by hand from the differences table. Then build the parts in §3.12.

## 7. Risks

- **Dependence on position.** The cm scripts find their code by position in `helix_codes`. The pilot keeps that vector in cm's setup step. The plan's list order is the run order, which is a different order, and must not be confused with it. Later, each script could ask `dw_run_indicators()` for its code instead. That is a change to the scripts, so it belongs to DW-Production.
- **Hidden dependencies between steps** through objects in the global environment. A single-indicator run that skips a step another one silently relies on will fail. `needs` makes the known ones explicit, and the pilot's comparison run finds the rest. One environment per sector, after the pilot, would turn the rest into clear errors.
- **Warnings ignored.** With every register finding a warning, a run can pass with many findings. The counts beside each verdict and the completeness report keep them visible; `enforcement:` is tightened one kind at a time, as the counts fall.
- **Two copies.** If RDM is edited directly, the register and RDM drift apart. Because both are owned by the same people (D16), drift is a lapse within one team, not a conflict between two. The differences table shows it, but cannot say which side changed until the three-way reconciliation (§3.12).
- **Two copies in DW.** Until the scripts read from the register (§3.12), the spec tables and the register both hold labels, units, sources and aggregation. The check warns where they differ.
- **Review load.** The seed writes many files at once. One PR per sector, and a seed report that lists only the disagreements, mean the owners read those, not every file.
- **Uneven coverage in RDM.** For example, only 42 of 821 codes have a Strategic Plan indicator. The completeness report shows this from the first day; the teams fill the gaps in the register, and the gaps are then published.
- **Long texts in YAML.** RDM's texts have paragraphs and curly quotes. The files are UTF-8 with block scalars, and the validator reports the file and line. Stata never reads the YAML, only the generated CSV.
- **Conflicts in the generated tables.** Two sector PRs both regenerate `generated/`. Rows are sorted by code, so conflicts are rare and touch different lines; when one happens, run the generator again.
- **Porting `dw_log_compare`.** Its comparison semantics feed the verdict, so PR 1 tests it against DW-Production's current behaviour (same inputs, same counts).
- **A scope left in the environment.** Outside a run, `dw_run_scope()` reads `DW_SCOPE_*`. A variable set in RStudio and forgotten would scope a later manual run of a conductor. It says so in a message the first time, and `dw_run()` never reads the variables.
- **A slow `load`** on large deposit files over Teams. `dw_use()` reads whole files; `cols =` keeps a load small; caching is not in v1.

## 8. Not in scope

- Moving the sector input files (`ed_uis_unicef_ind.csv`, `pv/`, the label files, the hva tables). They stay where they are; the seed reads them.
- Changing the spec tables. Later, they could read from the register (§3.12); that is DW-Production's change.
- Writing to RDM or to the SDMX registry (D16).
- A custom editing application (§3.13).

## 9. What changed, and why

| Version | Change | Reason |
|---|---|---|
| v2 | The per-indicator scripts, `needs` and their order moved from the register to the plan | v1 split one domain's wiring across two files with different owners. |
| v2 | The register is YAML, plus a generated, committed CSV | JP's decision: YAML for people, CSV for Stata and Excel. |
| v2 | The pending list is absorbed now and retired after the pilot | The function that reads it is DW-Production code. |
| v2 | Producer-mode single-indicator export allowed for an indicator with its own script | v1's refusal blocked the correction workflow, when the file written is complete. |
| v2 | A single-indicator run returns the fresh rows | Otherwise `load` would show the old values. |
| v2 | `on_error`, stop in RStudio and continue unattended | Catching every error lost the traceback and the objects needed for debugging. |
| v2 | `dw_log_output` and `dw_log_compare` move into the toolkit; output without a comparison is unverified | v1 depended on DW's private globals and kept the project conductor's false clean. |
| v2 | The output rule is "an output belongs to one node" | v1's "every output is unique per node" was wrong: many indicators share one file. |
| v3 | `action = "check"`, and a schema for metadata completeness | JP: check that the indicators in the scripts are registered, and how complete each indicator's metadata is. |
| v4 | Everything under `010_metadata`, including the plan | JP's decision. |
| v4 | The register is the origin of the production fields, the reference metadata and RBM, prefilled from what exists | JP: one place where teams understand and maintain their metadata, RDM fields included. |
| v4 | `reference/` and `generated/` folders | Split by who edits a file. |
| v4 | Names held in the register; an optional output `label` | DW's labels differ from the codelist on purpose (§2.3). |
| v4 | RBM fields are RDM's: `sdg_target`, `sp_indicator`, `indicator_type` | unicefdata showed that RDM already has them. |
| v4 | The alternative discussed on 18 Dec, joining RDM's fields at build time and never copying them, dropped | With the register as the origin, copying is the seed, and the differences table keeps the published copies honest. |
| v5 | One file per indicator | JP's decision (refined in v6). |
| v5 | Every register finding warns, never stops a run, for now; `enforcement:` per kind, and `strict =` | JP: gradual and flexible; the code must work with most fields blank. |
| v5 | `dw_indicator_seed()` writes the prefilled files, filling only blanks | JP: prefill the files; a rerunnable seed keeps the start gradual. |
| v6 | A master per sector, plus an optional deep dive per indicator; each field in one of the two | JP: one master file per sector, followed by an indicator-specific deep dive. |
| v6 | `production` nested into `unit`, `source` and `aggregation`; units, sources and aggregation from the spec tables | JP's decisions; the spec tables are what the code uses. |
| v6 | A node that logged nothing is unverified; a `compare:` block; `dw_run()` logs per-indicator outputs itself | Review B1: v5 still let gn and the cm scripts come out clean with nothing checked. |
| v6 | The toolkit's log helpers mirror the four legacy globals during the transition, with the full signature | Review B2: otherwise the project conductor and `dw_run_summary` lose their records at the pilot. |
| v6 | Fresh rows and after-export checks read the file just written, not `dw_use()` | Review I1: in reviewer mode, `dw_use()` returns the canonical copy. |
| v6 | Outputs relative to the working-data root; per-indicator outputs in the plan; cm's master is `CPD/PT_CM.csv` | Review I2: sector folders are mapped by DW's profile, and v5's example was wrong. |
| v6 | `~` never erases a default; values typed by the schema; the seed fills `~` lines in place | Review I3–I5: verified with R's `modifyList()` and `yaml`. |
| v6 | Long texts from unicefdata's details file; a finding for cut texts | Review I6: 92 definitions in the main file end in "...". |
| v6 | The codelist column is `INDICATOR_NAME`; a broken schema stops | Review I7, approved by JP as D18's one exception. |
| v6 | `check` never writes; findings mapped to kinds; `make validate` instead of a `tools/check` DW-Production does not have | Review I8. |
| v6 | Run state always cleared on exit | Review I9. |
| v6 | Labels by sex; `uses` for input codes; `replaced_by`; "pending, now in the codelist"; dataflows written in full; sibling names | Review I10 and the minor findings. |
| v6 | Five PRs instead of one, the `dw_log` port first | Review: one PR covered seven subsystems; JP's decision. |
| v6 | §2 corrected: five spec tables, none with a dataflow; pv's own path; the codelist's two columns; the `.do` files; the attribute counts | The fact check. |
| v7 | §3.14 and D23: `dw_run()` as the implementation of DW-Production #447; several sectors, domains or codes per call; `selects: indicators`; an unsupported selection stops; `dw_run_scope()` | #447 asks the same question from the conductors' side; one design, not two. v6 let a step that ignored the selection make everything without saying so. |
| v7 | D23 accepted | JP, 18 Dec. |
| v7 | `dw_log_compare()` gains `indicators` and `indicator_col` in PR 1 | #447, point 3: a partial run must not report skipped codes as removed; adding it in PR 1 keeps the vendored signature stable. |
| v7 | DW-Production's terms throughout: project profile, project conductor, sector conductor | JP, 18 Dec: "use project conductor in the toolkit too"; the toolkit's handbook (#461) and DW-Production's chapter 103 then say the same. |
| v7 | PR 1's run state is created only if absent; `note = ""`; the profile's lines at 4afab04 | The toolkit is sourced into the global environment in DW-Production, and four sectors re-source the profile mid-run, unguarded. |
| v6 | Editing in three stages | JP: a GUI on GitHub Pages; staged so that nothing needs new infrastructure to start. |
| v6 | No RBM field required for now; RDM's owners are the unit chiefs and database managers, named per sector in `owners` | JP's decisions (D11, D16). |
| v6 | §2 brought up to DW-Production `dev` 4afab04: the vendored folder split, the profile's line numbers, the project conductor's reset and collect; `dw_log_compare` refuses missing or duplicated keys | The DW-Production thread's notice of 18 Dec, and #455. |
| v6 | Documentation in every PR: R help pages, two new handbook chapters, a README for the owners, DW-Production's pages | JP: include drafting of the handbook sections where relevant. |
| v8 | D24: clean means every output a node logged was compared; per-indicator outputs count through the node's assembled file | JP, 19 Dec. PR 2's review found §3.10 contradicting itself, and the built code following the weaker rule. |
| v8 | A run binds its own `log_message()` and puts back the one that was there | JP, 19 Dec. A test showed a finished project conductor's `log_message()` writing into whatever file took its closed log's connection number. |
| v9 | D25: `dw_log_output(compare = FALSE)`, with a required note, for files not compared on purpose; listed in every run summary | JP, 19 Dec. DW-Production's trial of PR 1 found pv's three uncompared outputs. |
| v10 | D22 amended: a code PR keeps its help pages, NEWS entry, generated tables and the edits that keep the book true; a documentation thread writes the chapters and sections; a brief for each thread in `docs/` | JP, 19 Dec: one thread for the Quarto handbook and another for the code of the libraries, so that documentation does not wait on code. |
