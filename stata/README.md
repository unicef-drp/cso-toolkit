# stata/ — cso-toolkit (Stata)

Stata implementation of the [cso-toolkit](../) IO and mode contract:
reading, writing and comparing files, paths and keys, the collaboration
model, the reviewer no-API gate, config loading, and aggregation with the
map of country groups. It is a scoped subset of the
[R](../r/) and [Python](../python/) siblings. Stata reads every API
cache but fetches only the `csv` and `github_raw` sources itself (so
`dw_pop` reads the World Bank population a producer fetched with R or
Python), and has no Parquet or RDS formats.

## Status

- **First Stata release** — `v0.2.0` (2026-05-24).
- **Current release** — `v0.16.0`.
- **Public commands** — the `.ado` files in [`src/`](src/) whose names
  do not start with `_`, each with a `.sthlp` help file: `dw_save`,
  `dw_use`, `dw_compare`, `dw_collaboration`, `dw_require_no_api`,
  `dw_load_config`, `dw_map_drive`, `dw_mkdir`, and since v0.16.0
  `dw_root`, `dw_resolve_path`, `dw_is_canonical`, `dw_verify_z`,
  `dw_isid`, `dw_merge`, `dw_verbosity` and `dw_toolkit_version`.
- **Internal helpers** — the `_dw_*.ado` files: `_dw_shell`,
  `_dw_sha256`, `_dw_utc`, `_dw_json`, `_dw_git`, `_dw_iso_ms`,
  `_dw_preflight`, `_dw_normpath` and `_dw_csv_write`. The commands call
  them for the hash, the UTC time, reading a sidecar, the git checks,
  comparing paths and writing CSV. They have no help files.
- **Formats** — `dw_use` reads `.dta` / `.csv` / `.tsv` / `.csv.gz` /
  `.tsv.gz` / `.xlsx`; `dw_save` writes `.dta` / `.csv` / `.tsv` /
  `.csv.gz` / `.tsv.gz`, with the bytes R and Python write. Parquet / RDS
  remain R+Python-only by design.

## Installation

Vendoring is the **production model** (drop the `.ado` and `.sthlp`
files, the internal `_dw_*.ado` helpers included, into the consumer's
`ado/` or extend the `adopath`). `dw_save`'s `sha256`, UTC `written_at`
and multi-producer guards run the operating system's hasher, clock and
git through `shell` (#334), with the Java that ships with Stata and a
Mata routine as fallbacks for the hash; no Python is needed.

[`cso_toolkit.pkg`](cso_toolkit.pkg) and [`stata.toc`](stata.toc) also
let Stata's `net install` copy the commands (Option C). A `net install`ed
copy lives in your own ado folder, outside the project, so the project no
longer records which release it ran: vendoring stays the production
model.

### Option A — extend the adopath (development)

```stata
adopath ++ "C:/Github/myados/cso-toolkit/stata/src"
which dw_save
```

### Option B — copy into the project's personal adopath (production)

Copy the contents of [`src/`](src/) into the consumer's `ado/` (or
`PERSONAL` adopath). Stata picks them up automatically; pin the vintage
in `.toolkit_manifest.yml`:

```yaml
source: "unicef-drp/cso-toolkit"
pulled_version: "vX.Y.Z"
pulled_date: "YYYY-MM-DD"
```

Stata has no `cso_toolkit_*` commands: to update, copy the files of the
new release and edit the pin by hand.

### Option C — `net install` from a release or a folder

```stata
* From a release tag (replace vX.Y.Z):
net install cso_toolkit, from("https://raw.githubusercontent.com/unicef-drp/cso-toolkit/vX.Y.Z/stata") replace
* Or from a local copy of this folder (a clone or a vendored copy):
net install cso_toolkit, from("C:/Github/myados/cso-toolkit/stata") replace
dw_toolkit_version
```

The files go to your PLUS ado folder. `dw_toolkit_version` reports the
release the commands came from.

## Layout

```text
stata/
├── README.md                   # this file
├── cso_toolkit.pkg             # what net install copies (every file in src/)
├── stata.toc                   # the package list net from shows
├── field_check/                # one-off check of a user's computer (#334); see Testing
│   ├── README.md
│   └── field_check.do
├── src/
│   ├── README.md               # per-helper catalogue + lineage table
│   ├── dw_save.ado             # uniform save() wrapper + .provenance.json sidecar
│   ├── dw_save.sthlp
│   ├── dw_use.ado              # uniform read() with the mode-branched resolver
│   ├── dw_use.sthlp
│   ├── dw_compare.ado          # compare two .dta files on idvars + valuevars
│   ├── dw_compare.sthlp
│   ├── dw_collaboration.ado    # the project's collaboration model (cso_project.yml)
│   ├── dw_collaboration.sthlp
│   ├── dw_mkdir.ado            # recursive mkdir (Stata's built-in is not)
│   ├── dw_mkdir.sthlp
│   ├── dw_require_no_api.ado   # reviewer-mode no-API gate
│   ├── dw_require_no_api.sthlp
│   ├── dw_load_config.ado      # YAML config loader (AppLocker-safe)
│   ├── dw_load_config.sthlp
│   ├── dw_map_drive.ado        # map the team network drive (port of datalib mapzdrive)
│   ├── dw_map_drive.sthlp
│   ├── dw_root.ado             # the root of a kind of data (wrk, raw, meta)
│   ├── dw_resolve_path.ado     # a warehouse path from a root, sector, vintage and name
│   ├── dw_is_canonical.ado     # is a path in the canonical deposit?
│   ├── dw_verify_z.ado         # does a Teams file match its Z: copy?
│   ├── dw_isid.ado             # stop unless the keys identify every observation
│   ├── dw_merge.ado            # a left join that checks the keys' cardinality
│   ├── dw_verbosity.ado        # the session's progress and debug switches
│   ├── dw_toolkit_version.ado  # the release these commands come from
│   ├── (a .sthlp for each)
│   ├── _dw_normpath.ado        # internal: a path in one form, for comparing paths
│   ├── _dw_csv_write.ado       # internal: CSV / TSV / gzip writer for dw_save
│   ├── _dw_shell.ado           # internal: one command line through shell
│   ├── _dw_sha256.ado          # internal: a file's SHA-256 (OS hasher, Java, Mata)
│   ├── _dw_utc.ado             # internal: the current UTC time
│   ├── _dw_json.ado            # internal: a JSON reader in Mata
│   ├── _dw_git.ado             # internal: a file's branch, commit and whether it is settled
│   ├── _dw_iso_ms.ado          # internal: an ISO-8601 time in milliseconds UTC
│   └── _dw_preflight.ado       # internal: the multi-producer guards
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

* 2. (optional) Refuse live API calls in reviewer mode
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

1. The target path lies under `$teamsWrkDataCanonical` /
   `$teamsRawDataCanonical` AND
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

- **No Stata `dw_api_fetch`** yet. External API access in Stata
  pipelines should still route through R or Python and write the cache
  to a path Stata can `use`. `dw_require_no_api` enforces this for
  reviewer sessions; producer pipelines wanting Stata-native HTTP
  should call R / Python and hand back the cache via `dw_use`.
- **No Stata `dw_pop`, and `dw_groupings` never fetches.** Merge a
  population variable before `dw_aggregate_groupings` and name it in
  `weight()`. `dw_groupings` reads the frozen release file that a
  producer fetched with R or Python and deposited with its
  `.provenance.json`; when the file is missing it stops (error 601).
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

The suites are [`tests/test_*.do`](tests/), one do-file per area: the
`dw_save` contract and its guards, `dw_collaboration`, `dw_use`,
`dw_compare`, `dw_load_config`, `dw_require_no_api`, `dw_map_drive`, the
internal helpers, and the core commands of v0.16.0 (`test_stata_core.do`). A suite stops at its first failed `assert`. Each ends with the
line `global cert_suite_done 1`, which shows that it ran to the end.

GitHub's runners have no Stata licence, so the suites do not run in CI.
`sh tools/certify`, on a computer with Stata, runs every suite in its
own batch Stata. With `--record` it writes the results into the parity
certificate (`.parity/<hash>.json`).
See [How the three languages stay in step](../book/chapters/parity.qmd).

To run one suite by hand, from the repository root:

```stata
do stata/tests/test_dw_compare.do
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
