# `dw_run()` and the indicator register: plan, 18 December 2026 (v5)

Status: **draft for review**. Nothing is implemented. Design issue: #462. Handbook background: "Wiring the run" (#461). §9 lists what changed in each version, and why.

v4 makes `01_dw_prep/010_metadata/` the home of the indicator metadata. It holds the wiring of the run and, for each indicator:
- what the run needs;
- the reference metadata that RDM and the SDMX indicator profile publish;
- how the indicator reports on results (SDG, Strategic Plan).

It is prefilled from what DW-Production, the codelist and RDM already hold.

v5 makes the start gradual (JP, 18 December):
- the files are prefilled, and most fields may stay blank;
- everything the register finds is a warning that never stops a run: gaps, and drift from the deposit, the codelist or RDM;
- rules are made strict later, one kind at a time, in `_schema.yml`, without a code change.

## 1. Goal

Two things, built together because each needs the other:

1. **One runner.** One R function, `dw_run()`, runs any part of a repository's pipeline: the whole of it, one sector, one domain of a sector, or one indicator.
   - It works the same way at every level, interactively in RStudio or unattended.
   - It can load data that has already been produced instead of running.
   - It never reports success for a run it could not check.
2. **One place for indicator metadata.** Every indicator DW produces has one file, kept by its sector's team and reviewed by the sector lead. The file holds everything about the indicator: how it is produced, how it is described, and how it reports on results.
   - The files are prefilled from what already exists.
   - A check shows each team how complete its metadata is, and where the published copies (RDM, the codelist) differ from it.

Each fact has one place, all under `01_dw_prep/010_metadata/`:

| Fact | Where | Kept by |
|---|---|---|
| How the pipeline is wired: sectors, domains, steps, per-indicator scripts and their order | `run_plan.yml` | developers |
| Everything about one indicator | `register/<sector>/<CODE>.yml` | the sector's team, reviewed by its lead |
| Defaults shared by a sector's indicators | `register/<sector>/_sector.yml` | the sector lead |
| What each field means, which fields are required, their allowed values, where each is published | `register/_schema.yml` | the DW team |
| Frozen copies of outside sources: the codelist, RDM | `reference/` | refreshed by a script, never edited |
| Tables made from all of the above, for Stata, Excel, dashboards and the hand-off to RDM | `generated/` | `dw_indicator_register()`, never edited |

Conductors stop listing their children. R comes first; Python and Stata follow once the R version has run in DW-Production.

## 2. What exists today

### 2.1 The runner and the conductors (DW-Production `dev`, f78635a)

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
- **The run records.** The profile keeps `dw_created_files`, `dw_compare_log` and `dw_repro_problems` (filled by its own `dw_log_output()` and `dw_log_compare()`), plus `dw_run_summary(sector)`, which writes `last_run_<sector>.json`. All are kept for the whole run, so the runner skips the JSON when more than one sector runs.
- **Stata reads YAML only through a hand-rolled parser** for a documented subset (`dw_load_config.ado:13`). It reads CSV natively.

### 2.2 How `010_metadata` is used

Every script reaches the folder through `dwMetaData`, which the profile sets to `01_dw_prep/010_metadata` (`profile_DW-Production.R:579`).

| File | Read by | What for |
|---|---|---|
| `cl_unicef_indicator.csv`, `indicator_codes_pending.csv` | `dw_check_indicator_codes()`, before each write in **ed, econ, spp and wt only** | Stops a write whose code is neither official nor pending |
| `ed_uis_unicef_ind.csv` | ed, steps 1–2 | Maps UIS codes to UNICEF codes |
| `ed_indicator_labels.csv` | ed, step 3 | Labels written into the output |
| `gn_external_indicator_labels.csv` | gn, step 1 | Source labels, kept word for word |
| `hiv_indicator_reference_data.dta`, `helix_region_codes.dta` | hva (R, and the old `.do`) | An indicator reference merge; the region of each country |
| `pv/`: 5 files, with a SHA-256 manifest | pv setup and aggregation | Frozen regions, population, labels and SDMX schema |
| `indicator_labels.md` | nothing (documentation) | The label convention |

### 2.3 Indicator metadata is already kept, in many places

- **Code lists.** `cl_unicef_indicator.csv` is a frozen copy of CL_UNICEF_INDICATOR: 821 codes, with source URL, date and SHA-256. Next to it, `indicator_codes_pending.csv` holds 2 codes, with the columns INDICATOR, INDICATOR_NAME, DATAFLOW, REQUESTED_ON, REPLACES and NOTE.
- **Spec tables in code.** econ, spp, wt and pv each have a `*_indicator_spec()` function that returns one row per indicator: INDICATOR, INDICATOR_LABEL, INDICATOR_LABEL_IDW, the dataflow, the source series and the weights. wt's file also lists retired codes and their replacements.
- **Label files.** `ed_indicator_labels.csv`, `gn_external_indicator_labels.csv` and `pv/indicator_labels.csv`. Output labels differ from the codelist's names on purpose:
  - econ's label says what the series actually measures, and the codelist's name is kept beside it as INDICATOR_LABEL_IDW;
  - gn keeps source labels word for word;
  - one code can have different labels by sex (`indicator_labels.md`).
- **A table like RDM's, kept by one sector.** `hiv_indicator_reference_data.dta` covers 29 HIV indicators. It has domain, subdomain, description, SDG, SP, SOWC and Countdown flags, numerator, denominator, data source and data provider.
- **SDMX attributes are set in the scripts.** UNIT_MEASURE appears in 28 scripts, UNIT_MULTIPLIER in 29, DATA_SOURCE in 37, OBS_FOOTNOTE in 36, SERIES_FOOTNOTE in 20 and OBS_STATUS in 18.

### 2.4 What unicefdata already holds

unicefdata (`develop` 6f534fa4, metadata synced on 14 December 2026) joins CL_UNICEF_INDICATOR with UNICEF's Reference Data Manager (RDM, `rdmapi.unicef.org`).
- The joined records are in `metadata/current/_unicefdata_indicators.yaml`.
- The long texts are in `_unicefdata_indicator_details.yaml`.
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

Two notes on these fields:
- **`unit` is empty for every code.** Units come from the data, not from RDM.
- **RDM's sector, domain and subdomain are not DW's folders.** They are UNICEF's thematic classes; for example, "Child protection and development", "Child Protection" and "Child marriage".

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
4. `finish`: the assembly. It runs after a full run of the node, but not after a single-indicator run (§3.6).

An existing conductor can be a node's single step, so a sector moves over without a rewrite.

### 3.2 The register: one file per indicator

**The layout.**

```
01_dw_prep/010_metadata/
  README.md                  # what lives here, who edits what, how to add an indicator
  run_plan.yml
  register/                  # edited by hand
    _schema.yml
    cpd/
      _sector.yml            # defaults for cpd's indicators: lead, custodian, …
      PT_F_20-24_MRD_U18.yml
      …
    ed/
      …
  reference/                 # frozen copies of outside sources; each has a provenance note (source, date, SHA-256)
    cl_unicef_indicator.csv
    rdm_indicators.yml
    rdm_vocabulary.yml
  generated/                 # written by dw_indicator_register(); never edited; checked for freshness
    indicator_register.csv
    metadata_completeness.csv
    downstream_differences.csv
  ed_uis_unicef_ind.csv, pv/, …   # sector inputs: unchanged
```

The folders split files by who edits them and how they change:
- `register/` is edited by hand.
- `reference/` is refreshed by a script.
- `generated/` is written by the toolkit.

There is no `rbm/` folder. RBM fields describe each indicator, so a separate folder would give every indicator two files, and the two would drift apart. There is no `metadata/` folder either: inside `010_metadata` it would mean the same thing twice. The name is `register`, not `registry`, because in SDMX "the registry" is the structure server that the codelist comes from.

**Why one file per indicator.**
- **Size.** The files now hold paragraphs: definition, concepts, limitations, computation method. A sector file with 125 indicators would run to thousands of lines.
- **One record.** One file per indicator matches one RDM record.
- **Small PRs.** A PR touches only the indicators it changes.
- **Review.** A folder per sector lets `CODEOWNERS` send each folder to its lead.

The generated CSV still gives the list view, one row per indicator.

**One indicator's file.**

```yaml
# register/cpd/PT_F_20-24_MRD_U18.yml
code: PT_F_20-24_MRD_U18
status: active                       # active | pending | retired
domain: cm                           # a domain of the sector in run_plan.yml

production:                          # what the run needs: DW's own
  dataflow: UNICEF:PT_CM(1.0)
  output: cm/PT_CM.csv               # relative to the sector's working-data folder
  label: ~                           # only when the label written differs from the name
  unit_measure: PCNT
  unit_multiplier: 0

metadata:                            # reference metadata: published by RDM and the SDMX indicator profile
  name: Percentage of women (aged 20-24 years) married or in union before age 18
  definition: Percentage of women (aged 20-24 years) married or in union before age 18
  numerator: Number of women aged 20-24 years married or in union before age 18
  denominator: Number of women aged 20-24 years
  computation_method: >-
    Number of women aged 20-24 who were first married or in union before age 15
    (or before age 18) divided by the total number of women aged 20-24 in the
    population multiplied by 100
  custodian: Division of Analysis, Planning & Monitoring, UNICEF
  sector: Child protection and development
  domain: Child Protection
  subdomain: Child marriage

rbm:                                 # how the indicator reports on results
  sdg_target: 5.3.1                  # RDM's field name for the SDG indicator number
  sp_indicator: ~
  indicator_type: Impact             # Impact | Outcome | Output | Other

flags:
  is_sdg: true
  is_sowc: true
  is_countdown2030: false
  is_unicef_custodian: true
```

The `metadata`, `rbm` and `flags` values above are this code's RDM record, as unicefdata holds it. The `production` values are placeholders.

The rules:
- **Names.** The sector comes from the folder and the code from the file name; `code:` must match the file name.
- **Field names.** Inside `metadata`, `rbm` and `flags`, fields keep RDM's machine names, so the comparison with RDM is field for field, with no mapping table. `_schema.yml` gives each field its plain label.
- **Empty fields.** Most fields may stay empty (`~`) for now. The prefill writes every field the schema lists, empty where nothing is known, so each file shows its own gaps. The completeness report counts them.
- **Defaults.** `_sector.yml` holds defaults for every file of its sector (lead, dataflow, custodian, …). A file's own value wins.
- **Pending codes.** A `pending` code's file is its request. It holds the proposed `metadata.name`, the dataflow, and `requested_on`, `replaces` and `note`, as in today's pending list.

**The schema.**

```yaml
# register/_schema.yml
references:                                # frozen tables the check compares with, keyed by code
  codelist: {file: reference/cl_unicef_indicator.csv, key: INDICATOR}
  rdm:      {file: reference/rdm_indicators.yml,      key: code}

enforcement:                # warn (the default) or error, for each kind of finding; tightened one at a time
  register_files:  warn     # a file that does not parse; a file name, folder or code that do not match
  required_fields: warn
  allowed_values:  warn
  codelist:        warn     # a code in neither the codelist nor pending
  plan_register:   warn     # the plan and the register disagree
  deposit:         warn     # the deposit and the register disagree
  after_export:    warn     # what an export produced against the register (§3.9)
  downstream:      warn     # the register differs from the codelist or RDM
  generated:       warn     # a committed generated table is out of date

fields:
  status:                   {required: true, values: [active, pending, retired]}
  domain:                   {required: when the sector has domains}
  lead:                     {required: true, label: Sector lead (team handle)}
  production.dataflow:      {required: true}
  production.output:        {required: true}
  production.label:         {label: Label written in the output, when it differs from the name}
  production.unit_measure:  {expected: true}
  metadata.name:            {required: true, compare: codelist.NAME}
  metadata.definition:      {expected: true, compare: rdm.definition}
  metadata.numerator:       {expected: true, compare: rdm.numerator}
  metadata.denominator:     {expected: true, compare: rdm.denominator}
  # … the other metadata fields
  rbm.sdg_target:           {expected: true, compare: rdm.sdg_target, label: SDG indicator}
  rbm.sp_indicator:         {expected: true, compare: rdm.sp_indicator, label: Strategic Plan indicator}
  rbm.indicator_type:       {expected: true, compare: rdm.indicator_type,
                             values: [Impact, Outcome, Output, Other]}
  # … the flags
```

Each field can have:
- a `label`;
- `required` or `expected`;
- its allowed `values`, or `values_from` (a list in `reference/`);
- `compare`: the published field it is copied to.

A missing `required` value is a warning (§3.9). A missing `expected` value is only counted in the completeness report. Neither stops a run, so teams fill the fields in over time. `enforcement:` says, for each kind of finding, whether it warns or stops; every kind starts as `warn` (D18).

The toolkit knows nothing about RDM. A reference is any frozen table keyed by code, named in the schema. The toolkit's template schema has only the production fields; DW-Production's schema adds the metadata, RBM and flag fields.

**What `010_metadata` is the origin of.** The register is where these facts are kept and changed; RDM, the codelist and the SDMX indicator profile publish copies. A change is made in a register file and reviewed by the sector lead, and only then reaches RDM and the codelist.

How it reaches them is open (D16): an RDM write API, a file upload, or a request to RDM's owners. Until that is settled, `generated/downstream_differences.csv` is the hand-off list: every field where the register and a published copy differ.

### 3.3 Prefill: seeding the register from what exists

A seed script in DW-Production gathers the values from the sources below into one table, one row per code. The toolkit's `dw_indicator_seed()` then writes the files.
- Nothing is invented.
- Every field the schema lists is written, empty (`~`) where no source has a value.
- It fills only empty fields: a value already in a file is never changed. The seed can therefore run again as the sources improve, without undoing a team's edits.
- A seed report lists the source of every value it wrote, and every disagreement between sources.
- Each sector's lead reviews their folder in one PR.

| Field | Seeded from |
|---|---|
| which codes each sector has; `output` | the INDICATOR column of each deposited output |
| `domain` | the folders, and the plan |
| `metadata.name` | the codelist |
| `production.label` | the spec tables (econ, spp, wt, pv) and the label files (ed, gn, pv); written only where the label differs from the name |
| `production.dataflow` | the spec tables, the deposit's DATAFLOW column, then unicefdata |
| `production.unit_measure`, `unit_multiplier` | the deposit, when an indicator has one value; otherwise left empty for the lead |
| `metadata`, `rbm`, `flags` | unicefdata's RDM records |
| hva's SDG, SP, numerator, denominator and data source | `hiv_indicator_reference_data.dta`, compared with RDM |
| `pending` files | `indicator_codes_pending.csv` |
| `lead` | the team handles, in `_sector.yml` |

**When two sources disagree,** the seed uses the DW source for the `production` fields, because those describe what DW actually does. It uses RDM for the `metadata`, `rbm` and `flags` fields. Every disagreement goes into the seed report for the lead; hva's table against RDM is the first example.

After the seed, a refresh of `reference/` from unicefdata never rewrites a register file. It changes only what the differences report shows.

### 3.4 The generated tables

`dw_indicator_register()` reads `register/`, applies the `_sector.yml` defaults, validates against `_schema.yml` (§3.9), and returns one table. With `write = TRUE`, it writes `generated/`:

- **`indicator_register.csv`**: one row per indicator, sorted by code, with short fields only. The columns are INDICATOR, NAME, LABEL, SECTOR, DOMAIN, STATUS, DATAFLOW, OUTPUT, LEAD, UNIT_MEASURE, SDG_TARGET, SP_INDICATOR, INDICATOR_TYPE, REQUESTED_ON, REPLACES and SOURCE_FILE. Long texts stay in the YAML. Stata reads the CSV with `import delimited`.
- **`metadata_completeness.csv`**: for each sector and field, the number of indicators and the share filled.
- **`downstream_differences.csv`**: one row per difference, with the columns INDICATOR, FIELD, TARGET (`codelist` or `rdm`), REGISTER_VALUE and TARGET_VALUE.

All three are committed. They are made only from committed files (the register and `reference/`), so they are deterministic. `plan`, `check` and the consumer's `tools/check` warn when a committed table is out of date, and give the call that rebuilds it.

What a PR then shows:
- a PR that adds an indicator shows its new CSV row, with its name;
- a PR that refreshes `reference/` shows what changed in the published copies.

### 3.5 The calls

```r
dw_run()                                     # the whole plan
dw_run(sector = "gn")
dw_run(sector = "cpd", domain = "cm")
dw_run(indicator = "PT_F_20-24_MRD_U18_TND") # finds cpd/cm through the plan and the register
dw_run(sector = c("gn", "ed"))
dw_run(sector = "gn", action = "load")       # read the deposited outputs, run nothing
dw_run(indicator = "ED_ANAR_L02", action = "load")
dw_run(action = "plan")                      # dry run: validate, list what would run
dw_run(sector = "cpd", action = "check")     # do code, deposit, plan and register agree? how complete is the metadata?
dw_run_indicators()                          # inside a step: the codes asked for, or NULL
dw_indicator_register(write = TRUE)          # rebuild generated/
```

The arguments of `dw_run()`:

| Argument | Default | Meaning |
|---|---|---|
| `sector`, `domain`, `indicator` | `NULL` | The selection. `domain` needs `sector`, unless `indicator` finds it. |
| `action` | `"export"` | `"export"`, `"load"`, `"plan"` or `"check"`. |
| `on_error` | `if (interactive()) "stop" else "continue"` | §3.8. |
| `plan` | the profile's `dw_run_plan`, else `<projectFolder>/run_plan.yml` | The plan file. DW-Production's profile sets `dw_run_plan` to `01_dw_prep/010_metadata/run_plan.yml`. |
| `strict` | `FALSE` | Treat every register finding as an error, for this call only (§3.9). |
| `log_file` | `NULL` | `NULL` derives `logs/dw_run_log_<branch>_<user>.txt`; a path overrides it; `FALSE` turns the log off. |
| `quit_on_failure` | `!interactive()` | Exit status 1 when an unattended run fails; RStudio is never closed. |
| `verbose` | `NULL` | Resolved like every other toolkit function (`dw_verbosity()`). |

### 3.6 What runs, level by level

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

### 3.7 Actions

- **`export`** runs what §3.6 selects. Writes go where `dw_mode` sends them; the run keeps records and gives a verdict.
- **`load`** runs nothing. It reads each selected indicator's `output` with `dw_use()`, keeps the selected codes (all of a node's codes when a node is selected), and returns one data frame (`dplyr::bind_rows`). It makes no writes.
- **`plan`** is the dry run. It validates (§3.9) and prints the steps the same call would run with `export`, in order. It returns them invisibly as a data frame.
- **`check`** runs nothing and reads the deposit (§3.11).

`dw_run()` never changes `dw_mode`. Re-running without touching the deposit is reviewer mode.

### 3.8 Safety rules

- **Before anything runs:**
  - It checks that the profile is loaded (`projectFolder`).
  - It checks that the checkout has not moved since the profile was sourced (`repoBranch`/`repoCommit` against `.dw_git_info()`).
  - It runs the §3.9 validation, so a gap stops the run at the start, not halfway.
- **Producer mode and single-indicator runs:**
  - An indicator **with its own script** may be exported. Its script writes only its own file, and that file is complete. The verdict then says that the domain file was not reassembled, and gives the call that does it (`dw_run(sector = "cpd", domain = "cm")`).
  - An indicator **made by a shared step** is refused, with an envelope error. The filtered step would write a partial sector file into the canonical deposit. The error suggests reviewer mode, `action = "load"`, or a run of the whole node.
- **`on_error = "stop"`** (the default in RStudio) logs the error, then raises it again. RStudio shows it, `traceback()` works, and the objects are still in the session for debugging.
- **`on_error = "continue"`** (the default when unattended) writes the error and its call stack into the log, ends that node (later steps of the node depend on it), and goes on with the next domain or sector. The verdict says errors.
- **Steps run in the global environment**, as the runner and conductors do today, so the objects one step makes are there for the next. One environment per sector is a candidate after the pilot (§7).

### 3.9 Validation (`action = "plan"`, before every run, and in the consumer's `tools/check`)

**What stops a run, and what only warns.**
- **Only problems that make a run impossible, or put the deposit at risk, stop it.** These are the plan rules below, the stale profile, and the producer-mode rule (§3.8).
- **Everything about the register is a warning, for now (D18).**
  - Each warning names its kind of finding, so the kind can be made strict later in `_schema.yml` (`enforcement:`), or for one call with `strict = TRUE`.
  - The run's summary gives the number of warnings of each kind, beside the verdict, without changing the verdict.

**The plan (stops the run):**
- every step and script file exists;
- every step is `.R` (a `.do` is refused in v1);
- no sector or domain name is repeated;
- every `needs` code is in the same node, comes earlier in the list, and has no cycle.

**The register (warnings):**
- every file parses; a file that does not is skipped, with a warning that names the file and line, and its code counts as unregistered;
- the folder, the file name and `code:` agree, and no code appears twice (a code in two files counts as unregistered until one is removed);
- every code is in the codelist, or is `pending` with a `metadata.name`;
- every `required` field is set (after the `_sector.yml` defaults), and every value is one the schema allows;
- every `domain` exists in the plan under the folder's sector;
- every code in `indicator_codes_pending.csv` is `pending` in the register (during the pilot, until that file is retired);
- the committed `generated/` tables equal what the generator makes now.

**The plan against the register (warnings; for running, the plan wins):**
- every code the plan lists is registered under the same sector and domain;
- every `active` code is in a node of the plan;
- an output file belongs to one node only: many indicators share a file, but two nodes never write the same one.

**After an export, for each node** (outputs are read back from where they were written), all warnings:
- a code produced but not registered;
- a code registered `active` but not produced;
- a code produced while `retired`.

This control means the register cannot go stale unnoticed: every run shows where the register and what DW produces have drifted apart. Today only ed, econ, spp and wt check their codes before writing; this check covers every sector that `dw_run()` runs.

### 3.10 Console, log, records, verdict

- **Lines.** `▶️ Running <step>`, `✅ Completed <step> | Duration` and `❌ Error in <step> | Message`, each with `[timestamp] `, printed with `message()` and written to the log. The icons are written as `\u` escapes, and they mean what "Reading the console" says they mean. A domain gets a heading line; the run gets 🚀 at the start.
- **`log_message()`.** While a run is on, it is bound in the global environment if the profile has none, and removed at the end. Existing scripts that call it then write into the run log.
- **Nesting.** A `dw_run()` called inside a step reuses the open log, adds to the same records, and gives no verdict of its own.
- **The records move into the toolkit.**
  - `dw_log_output(path, note)` and `dw_log_compare(current, reference, by, numeric_value_cols, label)` become toolkit functions (R), with the same names and arguments as DW-Production's, so the profile's copies can be deleted at the pilot. #363 had planned this move for later.
  - They record into `dw_run()`'s own run state, per sector and domain, not into globals.
  - Called outside a run, they still print their result, as today.
- **The verdict**, per node and for the run, is one of four, with today's wording:
  - **errors:** a step failed;
  - **differs:** a comparison found added, removed or changed rows;
  - **unverified:** a comparison could not be made, **or the node wrote an output and compared nothing**;
  - **clean:** every output was written and compared, and none differs.

  A node with outputs and no comparison can no longer be called clean.
- **JSON summary.** When one sector ran and the profile defines `dw_run_summary()`, it is called, as today. Once the records are per node, `dw_run_summary` can move into the toolkit and write one JSON per sector for any run (§6, step 4).
- **The return value.** `dw_run()` returns, invisibly, a list with:
  - the steps, with their status and duration;
  - the records and the verdict for each node;
  - the overall verdict;
  - for a single-indicator run, the fresh rows.

### 3.11 `action = "check"`: do code, deposit, plan and register agree, and how complete is the metadata?

`plan` answers "what would this call run?"; `check` answers whether the scripts, the deposit, the plan, the register and the published copies tell the same story.
- It runs nothing.
- It works on the same selection as any call (whole, sector, domain, indicator).
- It prints a summary for each sector.
- It returns the full report invisibly, as a data frame with one row per finding.

**1. Scripts against the register (static, a heuristic).**
- It scans the selected steps and scripts for string literals that are codes in the codelist or the register, or that look like codes (upper-case segments joined by `_`, such as `PT_F_20-24_MRD_U15`).
- It reports:
  - a code that a script names but the register does not;
  - a code that a script names but that is registered under another sector or domain;
  - a code-shaped literal that is in neither the codelist nor the register.
- The report says what this scan cannot see: codes built at run time, or read from a mapping file or from the source data. ed, for example, maps UIS codes through `ed_uis_unicef_ind.csv`.

**2. The deposit against the register.** This is the reliable check of what is published now. It reads each selected node's `output` files from the canonical deposit and compares their INDICATOR values with the register. Each of these is a warning:
- a published code that is not registered;
- an `active` code that is not published;
- a `retired` code that is still published.

**3. The register against the plan:** the rules of §3.9.

**4. Completeness.** For each sector, and for each section (`production`, `metadata`, `rbm`, `flags`), it reports:
- the number of indicators;
- the share with each field filled;
- the codes missing a `required` field (a warning);
- the codes missing an `expected` field (counted only).

**5. Differences from the published copies.** It compares every field that has a `compare` with its reference, counts the differences per sector, and writes them to `generated/downstream_differences.csv`.

Each finding is a warning or an error, as `enforcement:` says; for now, all are warnings. With `strict = TRUE`, every finding is an error: `check` stops, and for an unattended run (`quit_on_failure`) or a CI step that means exit status 1.

### 3.12 Later, not in the first build

- **A three-way reconciliation.** It compares a value with the reference it was last reconciled against, taken from the git history of `reference/`. That tells a change made in the register, which is to be published, from a change made in RDM directly, which is to be brought back.
- **SDMX attribute defaults read from the register.** Scripts would read unit, unit multiplier and data source from the register instead of setting them in code.
- **The hand-off to RDM in RDM's own format**, once D16 is settled.
- **The Strategic Plan results framework in `reference/`**, to validate `sp_indicator`.

## 4. Decisions

A decision is settled once JP agrees. **JP** marks one he has made.

| # | Question | Proposal | Why |
|---|---|---|---|
| D1 | Name | `dw_run()` | Toolkit names are verbs, and it joins the `dw_run_*` family of `dw_run_summary`. |
| D2 | Register format | YAML for people, plus generated, committed CSV tables; one file per indicator, in a folder per sector, with `_sector.yml` defaults (**JP, 18 Dec**) | The files hold paragraphs; one file per indicator matches one RDM record, and keeps PRs and reviews small. |
| D3 | Names and labels | The register holds `metadata.name`; the codelist is a published copy, and differences are reported. An optional `production.label` holds the label DW writes, when it differs from the name | v3's "names only from the codelist" was wrong: DW's output labels differ from the codelist on purpose (§2.3). |
| D4 | The pending list | The register takes its columns now; `dw_check_indicator_codes()` reads the register after the pilot, and the pending list is then deleted | That function is DW-Production code used by several sectors; change it in DW-Production's thread. |
| D5 | Single-indicator export in producer mode | Allowed for an indicator with its own script; refused for one made by a shared step | Its own script writes a complete file; a filtered shared step writes a partial one. |
| D6 | `finish` on a single-indicator run | Skipped; the fresh rows are returned | Running it would assemble one fresh indicator with stale ones. |
| D7 | A failed step | `on_error`: stop in RStudio, continue unattended | Debugging needs the error and the objects at hand; an unattended run should not let one sector hide the others. |
| D8 | Records | `dw_log_output` and `dw_log_compare` move into the toolkit now; an output with no comparison is unverified | No dependence on DW's globals; closes the false clean. |
| D9 | Stata (`.do`) steps | Not in v1 | No active runner line uses one. |
| D10 | Where the plan lives | `01_dw_prep/010_metadata/run_plan.yml` (**JP, 18 Dec**); paths in it are relative to the repository root; the profile's `dw_run_plan` points to it | Everything about indicators and the run in one folder. |
| D11 | RBM fields | RDM's own: `sdg_target`, `sp_indicator`, `indicator_type`, and the flags. **JP to say which are required** | They already exist in RDM; new names would need a mapping. |
| D12 | Dry run and check | Two actions: `plan` and `check` (**JP, 18 Dec**) | Different questions; `check` reads the deposit, `plan` does not. |
| D13 | Folder layout | `register/`, `reference/` and `generated/` under `010_metadata`, plus a README; no `rbm/` or `metadata/` | Split by who edits a file and how it changes; RBM fields belong to each indicator's file. |
| D14 | What the register is | The origin of the production fields, the reference metadata and RBM; RDM and the codelist publish copies; prefilled from what exists (**JP, 18 Dec**, direction; the details are a proposal) | Teams see, understand and maintain their indicators' metadata in one place. |
| D15 | Field names | RDM's machine names, inside the `metadata`, `rbm` and `flags` sections; DW's own fields at the top and in `production` | A field-for-field comparison with RDM, and no clash between DW's `domain` and RDM's. |
| D16 | How changes reach RDM and the codelist | **Open: JP, with RDM's owners**: an RDM write API, a file upload, or a request. Until then, `downstream_differences.csv` is the hand-off list | Without this, the register is a well-kept copy, not yet the origin. |
| D17 | What the first build covers | Runner, register, prefill writer, completeness, and two-way differences; the three-way reconciliation and attribute defaults come later (§3.12) | Keeps the first PR reviewable. |
| D18 | How strict, for now | Gradual: the files are prefilled; most fields may stay blank; every register finding warns and never stops a run, including gaps and drift from the deposit, the codelist or RDM. `enforcement:` in `_schema.yml` tightens one kind at a time; `strict = TRUE` for one call (**JP, 18 Dec**) | Teams adopt it without the pipeline breaking, and the rules tighten as the metadata fills in. |
| D19 | Who writes the prefilled files | The toolkit's `dw_indicator_seed()`, from one table; DW-Production's seed script builds the table from its sources. It fills only empty fields | One tested writer; rerunning it never undoes a team's edits. |

## 5. The toolkit work (R, one PR into `develop`)

- **`r/R/dw_run.R`.** Exports `dw_run()` and `dw_run_indicators()`. Internal helpers:
  - the plan reader;
  - the validator;
  - the selector, which turns a call into an ordered list of steps;
  - the step executor (with `on_error`);
  - the run state and records;
  - the verdict;
  - `check` (§3.11).
- **`r/R/dw_indicator_register.R`.** Exports `dw_indicator_register(dir = NULL, write = FALSE, verbose = NULL)`.
  - `dir` defaults to `register/` next to the plan.
  - It reads the per-indicator files and the `_sector.yml` defaults, validates them against `_schema.yml` (required, values, `values_from`), joins the codelist names, and computes completeness and differences.
  - With `write = TRUE`, it writes `generated/`.
  - It is generic: references are named in the schema, so nothing in it is specific to RDM.
  - It also exports `dw_indicator_seed(data, dir = NULL, overwrite = FALSE, verbose = NULL)`. `data` has one row per code, with columns named as the schema's fields (`production.dataflow`, `rbm.sdg_target`, …). It writes one file per code, with every schema field in the schema's order, empty where `data` has no value. It fills only empty fields unless `overwrite = TRUE`, and returns a report of what it wrote.
- **`r/R/dw_log.R`.** Exports `dw_log_output()` and `dw_log_compare()`, ported from DW-Production's profile with the same arguments and behaviour. `dw_log_compare` calls `dw_compare()`.
- **Templates.** `templates/metadata/`: a README, `run_plan.yml`, `register/_schema.yml` (production fields only), `register/ex/_sector.yml` and two example indicator files, all small, commented, and with generic codes. The scaffolders are not changed yet.
- **Tests**, in a temporary project with fake steps, a fake codelist, a fake reference and fake register files:
  - selection at each level;
  - commented-out nodes;
  - `needs` order and pull-in;
  - `finish` skipped, and fresh rows returned, on an indicator run;
  - every validation rule in §3.9, each with its envelope;
  - `enforcement:`: each kind as `warn` and as `error`, `strict = TRUE`, and the warning counts beside the verdict;
  - a register with most fields blank, and a broken file skipped with a warning;
  - `dw_indicator_seed()`: writes every field, fills only blanks, never changes an existing value, `overwrite = TRUE`;
  - `_sector.yml` defaults, and a file's own value winning over them;
  - the schema: `required`, `expected`, `values` and `values_from`;
  - completeness counts, and differences against a reference;
  - freshness of `generated/`;
  - `on_error` stop and continue;
  - the four verdicts, including the new "output but no comparison";
  - nesting;
  - the stale profile;
  - the producer-mode rule both ways;
  - `load` with and without indicators;
  - the `plan` output;
  - `check`: each finding type, and `strict`;
  - the after-export register checks;
  - `dw_log_output` and `dw_log_compare` inside and outside a run.

  Every test passes `quit_on_failure = FALSE`.
- **Parity.** R only. Python and Stata are registered as gaps for the new functions, as the parity rules require. The coverage notes go in `book/_data/coverage.json`, owned by "Profiles and the mode switch".
- **Handbook.** A subsection "`dw_run()`: one runner for every level" in "Wiring the run", with generated badges. It covers the plan, the register and its schema, the generated tables, the calls, the actions, single-indicator runs, and the records and verdicts. The existing subsections keep describing DW-Production's runner as it is, and say that `dw_run()` replaces `run_r()`.
- **NEWS.** An "Added" entry.
- **Done means:**
  - the new tests and the full R suite pass;
  - `sh tools/check` passes;
  - the book renders with no warnings.

## 6. Order of work

1. **This plan, agreed.** D1–D19, except D16, which can stay open while building; #462 updated to match.
2. **Toolkit PR (R).** As §5. Reviewed and merged into `develop`. Not released yet.
3. **DW-Production pilot,** in DW-Production's thread, on a branch with the toolkit vendored from `develop`:
   1. **Freeze `reference/`.**
      - Move `cl_unicef_indicator.csv` and its provenance note there; this changes one path in `dw_check_indicator_codes.R` and one test.
      - Freeze `rdm_indicators.yml` and `rdm_vocabulary.yml` from unicefdata, with provenance (unicefdata version, RDM sync date, SHA-256).
   2. **Seed `register/` for every sector** (§3.3), with one PR per sector for its lead's review. Generate and commit `generated/`.
   3. **Write `run_plan.yml` for gn and cpd.** For cm, split `00_run_cm.R` into a setup step (which keeps `helix_codes`) and an assembly step (`finish`), and list the 13 scripts in the run order `00_run_cm.R` uses today.
   4. **Delete the profile's own `dw_log_output` and `dw_log_compare`**, in favour of the toolkit's.
   5. **Compare.** Run the runner and `dw_run()` in reviewer mode on the same commit. Expect the same outputs, byte for byte, and the same verdict. Expect one honest difference: a sector with outputs and no comparison now shows unverified.
   6. **Replace.** Only then replace the runner's sector lines with `dw_run()`, and the `make run-<sector>` targets with `dw_run(sector = …)`.
   7. **After the pilot,** `dw_check_indicator_codes()` reads the register, and `indicator_codes_pending.csv` is deleted.
4. **Move `dw_run_summary` into the toolkit,** so the JSON summary is written per sector for any run.
5. **Python, then Stata,** with the same plan and register files. Stata reads the generated CSV.
6. **Release** with the next minor version, after the pilot.
7. **Agree the hand-off with RDM's owners (D16),** then build the parts in §3.12.

## 7. Risks

- **Dependence on position.** The cm scripts find their code by position in `helix_codes`. The pilot keeps that vector in cm's setup step. The plan's list order is the run order, which is a different order, and must not be confused with it. Later, each script could ask `dw_run_indicators()` for its code instead. That is a change to the scripts, so it belongs to DW-Production.
- **Hidden dependencies between steps** through objects in the global environment. A single-indicator run that skips a step another one silently relies on will fail. `needs` makes the known ones explicit, and the pilot's comparison run finds the rest. One environment per sector, after the pilot, would turn the rest into clear errors.
- **Warnings ignored.** With every register finding a warning, a run can pass with many findings. The counts beside each verdict and the completeness report keep them visible; `enforcement:` is tightened one kind at a time, as the counts fall.
- **Two masters.** If RDM is edited directly, the register and RDM drift apart. The differences table shows the drift, but cannot say which side changed until the three-way reconciliation (§3.12). D16 is what removes the risk.
- **Review load.** The seed writes many files at once. One PR per sector, and a seed report that lists only the disagreements, mean a lead reads those, not every file.
- **Uneven coverage in RDM.** For example, only 42 of 821 codes have a Strategic Plan indicator. The completeness report shows this from the first day; the teams fill the gaps in the register, and the gaps are then published.
- **Long texts in YAML.** RDM's texts have paragraphs and curly quotes. The files are UTF-8 with block scalars, and the validator reports the file and line. Stata never reads the YAML, only the generated CSV.
- **Conflicts in the generated tables.** Two sector PRs both regenerate `generated/`. Rows are sorted by code, so conflicts are rare and touch different lines; when one happens, run the generator again.
- **Porting `dw_log_compare`.** Its comparison semantics feed the verdict, so the port needs its own tests against DW-Production's current behaviour (same inputs, same counts).
- **A slow `load`** on large deposit files over Teams. `cols =` and the INDICATOR filter keep it small; caching is not in v1.

## 8. Not in scope

- Moving the sector input files (`ed_uis_unicef_ind.csv`, `pv/`, the label files, the hva tables). They stay where they are; the seed reads them.
- Changing the spec tables. Later, they could read labels and dataflows from the register; that is DW-Production's change.
- Writing to RDM or to the SDMX registry (D16).

## 9. What changed, and why

| Version | Change | Reason |
|---|---|---|
| v2 | The per-indicator scripts, `needs` and their order moved from the register to the plan | v1 split one domain's wiring across two files with different owners. |
| v2 | The register is YAML, plus a generated, committed CSV | JP's decision: YAML for people, CSV for Stata and Excel. |
| v2 | The pending list is absorbed now and retired after the pilot | The function that reads it is DW-Production code. |
| v2 | Producer-mode single-indicator export allowed for an indicator with its own script | v1's refusal blocked the correction workflow, when the file written is complete. |
| v2 | A single-indicator run returns the fresh rows | Otherwise `load` would show the old values. |
| v2 | `on_error`, stop in RStudio and continue unattended | Catching every error lost the traceback and the objects needed for debugging. |
| v2 | `dw_log_output` and `dw_log_compare` move into the toolkit; output without a comparison is unverified | v1 depended on DW's private globals and kept the runner's false clean. |
| v2 | The output rule is "an output belongs to one node" | v1's "every output is unique per node" was wrong: many indicators share one file. |
| v3 | `action = "check"`, and a schema for metadata completeness | JP: check that the indicators in the scripts are registered, and how complete each indicator's metadata is. |
| v4 | Everything under `010_metadata`, including the plan | JP's decision. |
| v4 | The register is the origin of the production fields, the reference metadata and RBM, prefilled from what exists | JP: one place where teams understand and maintain their metadata, RDM fields included. |
| v4 | One file per indicator, in a folder per sector; `reference/` and `generated/` folders | The files now hold long texts; split by who edits a file. |
| v4 | Names held in the register; an optional output `label` | DW's labels differ from the codelist on purpose (§2.3). |
| v4 | RBM fields are RDM's: `sdg_target`, `sp_indicator`, `indicator_type` | unicefdata showed that RDM already has them. |
| v4 | The alternative discussed on 18 Dec, joining RDM's fields at build time and never copying them, dropped | With the register as the origin, copying is the seed, and the differences table keeps the published copies honest. |
| v5 | One file per indicator | JP's decision. |
| v5 | Every register finding warns, never stops a run, for now; `enforcement:` per kind, and `strict =` | JP: gradual and flexible; the code must work with most fields blank. |
| v5 | `dw_indicator_seed()` writes the prefilled files, filling only blanks | JP: prefill the files; a rerunnable seed keeps the start gradual. |
