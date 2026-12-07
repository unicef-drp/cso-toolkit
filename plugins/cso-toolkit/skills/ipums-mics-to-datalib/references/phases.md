# Phases and gates

Each phase ends at a check. Phases 0-2 run on one machine into local folders; nothing in them writes to a shared library. Phases 3-4 (network library) and the later cloud copy are separate processes, each started only on the library owner's explicit approval.

Folders used below (all local unless said otherwise):

- `<work>`: the working folder for this extract (verification records, unzipped extract, shard files, reports);
- `<local-root>`: a local folder with the datalib layout, used as `${datalib}` for the pilot and the full build (separate roots for pilot and full build);
- `${datalib}`: the network library root, only in phases 3-6.

## Before phase 0: the plan

Write a short plan for the extract (what arrived, counts, the vintage number, the sample map and its exceptions, open questions) and get the owner's answers to the open questions. Record decisions in it as they are made. Check the manifest for the highest `_vNN_A_IPUMS` (see `decisions.md` section 5).

## Phase 0: verify, then unzip

1. Make sure the delivery is complete (one zip per unit; an earlier partial delivery is not used).
2. `python -I tools/verify_extract.py fingerprint <zip-dir>`; compare unit, sample count, variable count and fingerprint with the record written when the extract was checked on the IPUMS side. Write `expected.tsv` from that record (not from this output).
3. `python -I tools/verify_extract.py unzip <zip-dir> --expected expected.tsv --out <work>`.
4. Optional, recommended for a new IPUMS release: `python -I tools/check_dat_original.py <zip> ...` must report `PROBLEMS: 0`.

**Gate:** every zip PASS (fingerprint, counts, `.dat` = syntax = expected, pairs, top-level do-file calls every syntax file, no unexpected members, CRC); `EXTRACT_RECORD.tsv` has a sha256 for every member. The v04 expected table:

| zip | unit | samples | variables | fingerprint |
|---|---|---|---|---|
| mics_0010.zip | hh | 237 | 583 | eefbf3dc8558 |
| mics_0011.zip | hl | 237 | 346 | 9dd26a79ba1e |
| mics_0012.zip | bh | 115 | 183 | 56ea4a3565a5 |
| mics_0013.zip | fs | 73 | 286 | dad3895932bf |
| mics_0014.zip | mn | 99 | 466 | ebc185a3851c |
| mics_0015.zip | ch | 237 | 858 | 2fbdf5e54790 |
| mics_0016.zip | wm | 237 | 968 | 6e0a249d8e5d |

## Prepare the tools

1. `python -I tools/vendor_cso_toolkit.py fetch --clone <cso-toolkit clone> --rev <commit> --out <work>/ado`; copy `tools/ipumsmics.ado` into the same folder. Record the commit in the plan.
2. Write `sample_map.tsv` (`decisions.md` section 6) and check it against the manifest.
3. Check Stata's Python integration (`stata-execution.md`).

## Phase 1: pilot

Four surveys, all units, into `<local-root-pilot>`: one single-sample survey, one or two with sub-samples, and one new to IPUMS. A short do-file run in batch (`/e`):

```stata
clear all
set more off
global datalib "<local-root-pilot>"
adopath ++ "${datalib}/_reference/ipums_mics/<vNN>_<extract>/ado"   // copy <work>/ado here first
local X "<work>/extract"
ipumsmics place BGD_2019_MICS, samples(bd2019a) from("`X'") vintage(<vNN>) createmaster
ipumsmics place KEN_2013_MICS, samples(ke2013b ke2013c ke2013d) from("`X'") vintage(<vNN>) createmaster
* ... the other pilot surveys
ipumsmics place KEN_2013_MICS, samples(ke2013b ke2013c ke2013d) from("`X'") vintage(<vNN>)   // must copy nothing
foreach s in BGD_2019_MICS KEN_2013_MICS /* ... */ {
    ipumsmics build `s', vintage(<vNN>) extract(<extract>)
}
capture ipumsmics build BGD_2019_MICS, units(hh) vintage(<vNN>) extract(<extract>)
display "rebuild without replace: rc=" _rc " (expected 602)"
display "PILOT_DONE"
```

Then the determinism rerun: `check_build.py ... --snapshot <work>/pilot/run1`, rebuild three outputs (one with sub-samples) with `replace` in a second batch run, and `check_build.py ... --baseline <work>/pilot/run1`.

**Gate:** `PILOT_DONE` in the log; second `place` copied nothing; rc 602 without `replace`; `check_build.py` exit 0 (reverse check, sentinel, rows = records, header = sidecar, id variables, sidecar sha256, datasignature); baseline `same` for the rebuilt outputs; the comparison with the previous vintage explained case by case (`pilot-findings.md`); runtime measured and a full-build estimate written into the plan. The owner approves the full build.

## Phase 2: full local build

```sh
python tools/full_build.py prepare --work <work>/full_build --root <local-root> --extract <work>/extract \
    --sample-map sample_map.tsv --vintage <vNN> --extract-date <extract> --ado-dir <work>/ado \
    --stata "<StataMP-64.exe>" --shards 4 --processors 2
python tools/full_build.py run --work <work>/full_build      # background; hours
python tools/full_build.py status --work <work>/full_build
```

Check `BUILD_PLAN.tsv` before `run`: every survey once, sensible shard estimates. Leave the machine's heavy work to the build while it runs; do not touch `<local-root>` or the shard files.

## Phase 2b: checks

`python -I tools/check_build.py <local-root> --vintage <vNN> --prev-root <copy of the previous vintage> --prev-vintage <vNN-1> --out <work>/check_report.tsv`.
The previous vintage is read where it already is (or from a verified local copy); the check only reads `.dta` headers.

**Gate:** zero status-file failures; `check_build.py` exit 0; the number of outputs equals the plan; every row-count change against the previous vintage has a recorded reason. Copy the reports into `<local-root>/_reference/ipums_mics/<vNN>_<extract>/`, with the zips as delivered, the top-level do-files, the sample map and `VERIFY_ZIPS.tsv` / `EXTRACT_RECORD.tsv`.

## Phase 3: stage on the library server (separate process, owner's approval)

- Copy the files to a staging folder on the library server, not straight into the library.
- Re-hash on the server itself (over SSH or a server-side task), not over a network share: large reads over a share can hang, and interrupted copies have left full-size files with missing content that a size check does not catch.
- Gate: every staged file's sha256 equals the local record (`EXTRACT_RECORD.tsv` for `.dat` and syntax, the sidecars for `.dta`, a fresh hash for build files and logs).

## Phase 4: deposit into the library (owner's approval)

- Deposit from staging with the library's deposit tool: temp file in the destination folder, re-hash, compare, rename; refuse if the target exists (no overwrite, ever).
- One `<file>.provenance.json` per file in `datalib-provenance/1`; for `.dta` and build files merge the build record under `"build"` and rewrite its `path` (`build-file.md`).
- Before staging, list the library read-only (over SSH): every `<S>_v01_M` master must exist, and no destination may exist yet. A master that is really missing is created with `datalib create` first. In v04 none was missing.
- Rebuild the deposit plan after the last edit to any file it lists (tools included). The NAS re-hash compares against the plan, so a tool edited after planning stops the deposit.
- Manifest rows: status `baseline`, origin = extract zip + its sha256 + download date. Commit and push the manifest per batch. Before starting, check nobody else is writing to the manifest or the library; keep clear of the library's scheduled integrity-check window (ask the owner when it runs).
- Gate: the library's quick verify reports 0 findings.
- Staging is emptied of data only after the library copy is re-checked (size, sha256, sidecar); the staging folder keeps its `STAGING_RECORD.tsv`, scripts and logs.

## Phase 5: prove the library route

Rebuild three surveys (one with sub-samples) from the library copy without writing to the library. A build file writes its outputs under `${datalib}` too, so set `datalib` to a scratch root that holds verified copies of what it reads: `<S>_v01_M/Data/dat/`, the adaptation's `Programs/` and `_reference/ipums_mics/<vNN>_<extract>/ado/`, fetched with `datalib clone` (which checks each file against the manifest). Snapshot the phase 2 sidecars first, run the deposited build files unchanged in batch, then `check_build.py <scratch> --vintage <vNN> --baseline <snapshot>`. Gate: every `datasignature` the same.

## Phase 6: datalib reads it

`datalib` in Stata, R and Python lists `<vNN>_A_IPUMS` for two surveys and loads a unit, and lists the master's `Data/dat` with `kind(master) section(data-dat)` (datalib 1.16.0 or later).

## Phase 7: retire

Retire staging per the convention above; delete or move the delivered zips from the download folder only on the owner's say-so (the copy in `_reference` is the kept one).

## Later: the cloud copy

A copy to the organisation's cloud share is separate again: made from the verified library copy, under that share's deposit governance, with its own approval and destination-side verification.
