# stata/ — cso-toolkit (Stata)

Stata implementation of the [cso-toolkit](../) IO and mode contract:
reading, writing and comparing files, paths and keys, the collaboration
model, the reviewer no-API gate, config loading, and aggregation with the
map of country groups. It is a scoped subset of the
[R](../r/) and [Python](../python/) siblings. Stata reads any API
frozen copy stored as CSV (or another format `dw_use` reads) but fetches only the `csv` and `github_raw` sources itself (so
`dw_pop` fetches the UN's population, and reads the World Bank's from the
copy a producer fetched with R or Python), and has no Parquet or RDS formats.

## Status

- **First Stata release** — `v0.2.0` (2026-05-24).
- **Current release** — `v0.25.2`.
- **Public commands** — the 53 `.ado` files in [`src/`](src/) whose
  names do not start with `_`, each with a `.sthlp` help file.
  [`src/README.md`](src/README.md) describes each one.
  - Reading, writing and comparing: `dw_use`, `dw_save`, `dw_compare`,
    `dw_mkdir`.
  - Paths, keys and the session: `dw_root`, `dw_resolve_path`,
    `dw_is_canonical`, `dw_verify_z`, `dw_isid`, `dw_merge`,
    `dw_verbosity`, `dw_toolkit_version`, `dw_load_config`,
    `dw_map_drive`.
  - The mode contract and collaboration: `dw_require_no_api`,
    `dw_collaboration`, `dw_set_collaboration`.
  - Provenance and the deposit: `dw_provenance_read`,
    `dw_provenance_diff`, `dw_profile_diff`, `dw_fetch_inputs`,
    `dw_check_deposit`, `dw_stage`, `dw_replace_z`.
  - Data in the repository first: `dw_sync_places`, `dw_commit_manifests`.
  - Frozen API fetches and publishing: `dw_api_inventory`, `dw_api_fetch`, `dw_use_fetch`,
    `dw_default_unicef_allowlist`,
    `dw_publish` (dry run).
  - Aggregation and groupings: `dw_aggregate_data_v2`,
    `dw_aggregate_data`, `dw_apply_time_window`,
    `dw_generate_agg_footnote`, `dw_nestweight`, `dw_pop`,
    `dw_groupings`, `dw_aggregate_groupings`.
  - Vendoring and updates: `cso_toolkit_check`, `cso_toolkit_diff`,
    `cso_toolkit_pull`, `cso_toolkit_sync`, `cso_toolkit_update`.
  - Profiles, reports and the contract auditor: `dw_profile_create`,
    `dw_profile_review`, `dw_generate_markdown_report`,
    `dw_process_all_csv_files`, `dw_test_scripts`.
  - Starting a repository and sector scripts:
    `create_research_project`, `create_official_stats_project`,
    `dw_create_sector_script`, `create_dw_sector_script`.
  - Running the pipeline from the run plan: `dw_run`,
    `dw_run_indicators`, `dw_run_scope`.
- **Internal helpers** — the 18 `_dw_*.ado` and `_cso_*.ado` files, with
  no help files. They compute the hash, the UTC time and the git checks,
  read JSON sidecars, compare paths, write CSV, list files, freeze URLs,
  and run the engines of vendoring and scaffolding (`_cso_vendor`,
  `_cso_project`).
- **Formats** — `dw_use` reads `.dta` / `.csv` / `.tsv` / `.csv.gz` /
  `.tsv.gz` / `.xlsx`; `dw_save` writes `.dta` / `.csv` / `.tsv` /
  `.csv.gz` / `.tsv.gz`, with the bytes R and Python write. Parquet / RDS
  remain R+Python-only by design.

## Installation

Vendoring is the **production model** (drop the `.ado` and `.sthlp`
files, the internal `_dw_*.ado` and `_cso_*.ado` helpers included, into the consumer's
`ado/` or extend the `adopath`). `dw_save`'s `sha256`, UTC `written_at`
and multi-producer guards run the operating system's hasher, clock and
git through `shell` (#334), with the Java that ships with Stata and a
Mata routine as fallbacks for the hash; no Python is needed.

Three packages, listed in [`stata.toc`](stata.toc), also let Stata's
`net install` copy the files (Option C):
[`cso_toolkit`](cso_toolkit.pkg) has the commands,
[`cso_toolkit_helpers`](cso_toolkit_helpers.pkg) the internal files they
call, and [`cso_toolkit_help`](cso_toolkit_help.pkg) the help files. They
are three because Stata takes at most 100 files in a package. A `net install`ed
copy lives in your own ado folder, outside the project, so the project no
longer records which release it ran: vendoring stays the production
model.

### Option A — extend the adopath (development)

```stata
adopath ++ "C:/Github/myados/cso-toolkit/stata/src"
which dw_save
```

### Option B — vendor into the project (production)

Copy the `.ado` and `.sthlp` files of [`src/`](src/) into the consumer's
`00_functions/stata/`, and put that folder on the adopath in the do-file
every session runs first:

```stata
adopath ++ "$rootFolder/00_functions/stata"
```

Pin the vintage in `00_functions/stata/.toolkit_manifest.yml`. A repository
that also runs R or Python has a folder and a manifest for each, at the same
release:

```yaml
source: "unicef-drp/cso-toolkit"
pulled_version: "vX.Y.Z"
pulled_date: "YYYY-MM-DD"
vendored: []              # the .ado files are copied by hand
```

`cso_toolkit_check` compares the pin with the latest release and with the
pins of the other languages' folders. To update, copy the `.ado` and
`.sthlp` files of the new release again and edit the pin.
`cso_toolkit_update` (or `cso_toolkit_pull`) does this for a vendored R or
Python copy only: with `$dwFunct` set to its folder, it rewrites the files
and the pin from a local clone of the toolkit, as the R and Python sync
helpers do. A write by `cso_toolkit_pull` or `cso_toolkit_sync`
needs `noconfirm`; `cso_toolkit_update` writes, and makes the commit,
without it.

### Option C — `net install` from a release or a folder

```stata
* From a release tag (replace vX.Y.Z):
do "https://raw.githubusercontent.com/unicef-drp/cso-toolkit/vX.Y.Z/stata/install_cso_toolkit.do"
* Or from a clone, naming its stata folder:
do "C:/Github/myados/cso-toolkit/stata/install_cso_toolkit.do" "C:/Github/myados/cso-toolkit/stata"
dw_toolkit_version
```

[`install_cso_toolkit.do`](install_cso_toolkit.do) runs `net install` for the
three packages and stops if one fails. You can also install them one by one
(`net install cso_toolkit, from("<folder>") replace`, and the same for the
other two): take all three, from the same release, because the commands stop
without `cso_toolkit_helpers`. In releases v0.16.0 to
v0.25.1 `net install` does not work ("package file too long", r(640)): use
option A or B for those.

The files go to your PLUS ado folder, or to the folder you set with
`net set ado`; the do-file names it. `dw_toolkit_version` reports the
release the commands came from.

## Layout

```text
stata/
├── README.md                   # this file
├── install_cso_toolkit.do      # installs the three packages below
├── cso_toolkit.pkg             # net install: the commands
├── cso_toolkit_helpers.pkg     # net install: the internal files they call
├── cso_toolkit_help.pkg        # net install: the help files
├── stata.toc                   # the package list net from shows
├── field_check/                # one-off check of a user's computer (#334); see Testing
│   ├── README.md
│   └── field_check.do
├── src/
│   ├── README.md               # per-command catalogue + lineage table
│   ├── <command>.ado           # the 53 public commands
│   ├── <command>.sthlp         # one help file for each
│   └── _dw_*.ado, _cso_*.ado   # the 18 internal helpers (no help files)
└── tests/
    ├── test_*.do               # one suite per area; run by sh tools/certify
    └── child_stata_user.py     # starts a child Stata for test_config_user_block.do
```

## Quick start

```stata
* 1. Bootstrap the session
adopath ++ "C:/Github/myados/cso-toolkit/stata/src"
dw_load_config                                          // reads ~/.config/user_config.yml
                                                        // -> sets $dw_mode + team* globals

* 2. (optional) Before a network call of your own: only a producer's session goes on
dw_require_no_api , context("ed/06_pull_uis")

* 3. Read with the mode-branched resolver
dw_use , filename("dw_ed_edu.dta") path("$teamsWrkData/ed")
* reviewer mode: tries Teams canonical -> Z: mirror -> repo-local + warning -> stop
* producer mode: local-first; canonical fallback when the literal is missing

* 4. ... data prep ...

* 5. Write with the producer / reviewer guard + .provenance.json sidecar
dw_save , filename("dw_ed_edu") path("$teamsWrkData/ed") ///
    idvars(REF_AREA INDICATOR)                          ///
    title("Education indicators")                       ///
    producer("01_dw_prep/012_codes/ed/example.do")      ///
    sources("UIS bulk SDG_092025")                      ///
    vintage("2026-05")
* writes dw_ed_edu.dta + dw_ed_edu.dta.provenance.json
```

## Mode contract (Stata side)

`dw_save` raises Stata error 459 when:

1. The target path lies in the canonical deposit (`dw_is_canonical`:
   under `$teamsWrkDataCanonical`, `$teamsRawDataCanonical` or
   `$teamsFolderCanonical`, under the Z: root `$dwZDrive`, or in the
   synced Teams library) AND
2. `$dw_mode == "reviewer"` AND
3. The caller did NOT pass `allow_canonical_write`.

This mirrors the R `dw_save()` `stop()` and the Python
`PermissionError` envelopes. The contract is enforced at call site —
not by convention.

## Provenance sidecar

`dw_save` emits `<path>.provenance.json` alongside the `.dta` (unless
`nosidecar`). It records `path`, `written_at`, `user`, `dw_mode`,
`schema` (rows and columns), the id variables (`idvars`, and `isid` as
R and Python write it), Stata's native content hash `datasignature`,
and a `metadata` block (`title`, `producer`, `sources`, `contact`,
`vintage` and any `metadata()` pairs). In a multi-producer project it
also records `collaboration`, `previous_sha256`, `previous_user`,
`previous_written_at`, `git_branch`, `git_commit`, and `takeover` when
that option is used.

The file's `sha256`, the key R and Python compare, is written when
`shell` can run. `dw_save` first asks the operating system's hasher
(`certutil`, `shasum` or `sha256sum`). If that gives no hash, Stata 17
or later uses the Java that ships with Stata. If Java cannot run
either, a routine written in Mata hashes files up to 1 MB. With `shell`,
`written_at` is an ISO-8601 UTC time. Without `shell`, the sidecar has
no `sha256` and `written_at` is the local date and time.

## Lineage

The three Stata helpers descend from the World Bank
[EduAnalyticsToolkit](https://github.com/worldbank/EduAnalyticsToolkit)
family:

| cso-toolkit      | EduAnalyticsToolkit ancestor                              |
|------------------|-----------------------------------------------------------|
| `dw_save.ado`    | `edukit_save.ado` / `savemetadata.ado` (Diana Goldemberg) |
| `dw_compare.ado` | `comparefiles.ado` / `edukit_comparefiles.ado` (Kristoffer Bjärkefur) |
| `dw_mkdir.ado`   | `rmkdir.ado` / `edukit_rmkdir.ado` (Kristoffer Bjärkefur) |

Each port keeps the upstream's algorithmic core and credits the
original author in its header. See [`src/README.md`](src/README.md) for
the full divergence rationale (naming, metadata model, scope).

Also new in the lineage table: `dw_use.ado`, `dw_require_no_api.ado`,
and `dw_load_config.ado` are cso-toolkit-native (no upstream port). The
`dw_use` resolver mirrors the R `dw_io.R::dw_use` and the Python
`dw_io.py::dw_use` contract.

## Known limitations

- **Stata fetches only the `csv` and `github_raw` sources.**
  `dw_api_fetch` reads any source's frozen table, but the other sources (UIS,
  the World Bank, SDMX and the rest) are fetched with R or Python, which
  freeze the table that Stata reads. `dw_require_no_api` stops a
  live call of your own outside a producer's session.
- **`dw_groupings` never fetches**, and neither does `dw_pop, source(wb)`.
  They read the frozen release file and the frozen World Bank population,
  which a producer fetches with R or Python; when a file is missing the
  command stops. `dw_pop` does fetch the UN's population, its default source
  and the default weight of `dw_aggregate_groupings`.
- **The UN's other scenarios need Java 17 or `gunzip`.** The UN publishes
  them in one compressed file. Stata unpacks it with its Java (17 or later),
  or with `gunzip` on a Mac or Linux. Without them, `dw_pop` stops and says
  to fetch it once in R or Python.
- **Stata `.parquet` / `.rds` reads are out of scope.** Auto-dispatch
  on the Stata side covers `.dta`, `.csv`, `.tsv` (gzipped too) and
  `.xlsx` only. Pipelines
  needing the binary formats route through R or Python and
  `dw_save()` to `.dta` for Stata consumption.
- **The file's `sha256` needs `shell`.** With `shell`, the SHA-256
  that R and Python compare comes from the operating system's hasher,
  then Stata's Java (Stata 17 or later), then Mata (files up to 1 MB)
  (#334). Where `shell` is disabled, the sidecar has only
  `datasignature`, and a multi-producer save stops unless `takeover`.
  A multi-producer save also stops when no route can hash the file or
  the UTC clock cannot be read.

## Testing

The suites are the [`tests/test_*.do`](tests/) files, one per area,
from the `dw_save` contract and its guards to aggregation, vendoring,
scaffolding and the worked examples. A suite stops at its first failed
`assert`. Each ends with the line `global cert_suite_done 1`, which
shows that it ran to the end.

To run them all from Stata, from the repository root:

```stata
do stata/qa/run_tests.do          // every suite; appends qa/test_history.txt
do stata/qa/run_tests.do LIST     // the suites and what each asks
```

Each suite runs in a batch Stata of its own, and a full run adds one
stanza to [`qa/test_history.txt`](qa/test_history.txt). The protocol for
a change and for a release is in [`qa/`](qa/): `README.md`,
`TESTING_GUIDE.md` and `test_protocol.md`.

GitHub's runners have no Stata licence, so the suites do not run in CI.
`sh tools/certify`, on a computer with Stata, runs every suite in its
own batch Stata. With `--record` it writes the results into the parity
certificate (`.parity/<hash>.json`).
See [How the three languages stay in step](../book/chapters/parity.qmd).

To run one suite by hand, from the repository root:

```stata
do stata/qa/run_tests.do dw_compare     // in a Stata of its own, with a verdict
do stata/tests/test_dw_compare.do       // in this session, line by line
```

[`field_check/`](field_check/) is not a suite. It holds one do-file that
a Stata user runs once on their own computer. It checks that `shell`,
the hasher, Stata's Java, the clock and git run there as Stata runs
them, makes guarded `dw_save` writes in a temporary test project, and
writes a log to send back. See
[`field_check/README.md`](field_check/README.md).

## See also

- [Top-level README](../README.md) — overview, three-role contract,
  vendoring rationale, versioning.
- [NEWS.md / Changelog](../NEWS.md) — per-release notes; the first
  Stata release is `v0.2.0`.
- [`stata/src/README.md`](src/README.md) — per-helper catalogue +
  lineage table.
- Sibling implementations of the same contract:
  - [`r/README.md`](../r/README.md) — R (full IO + API + sync)
  - [`python/README.md`](../python/README.md) — Python (full IO + API + sync)
