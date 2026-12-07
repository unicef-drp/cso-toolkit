---
name: ipums-mics-to-datalib
description: File an IPUMS MICS extract (mics_00NN.zip downloads, one per unit, each with syntax/*_mics.do and data/*.dat) into the datalib archive as a new vNN_A_IPUMS adaptation - verify the zips, unzip with a sha256 record, put the original .dat under <S>_v01_M/Data/dat, generate one reproducible build do-file per survey x unit with ipumsmics, build the harmonised .dta locally in parallel Stata batch sessions with cso-toolkit dw_save sidecars, check them, and hand over to a separate, approved transfer to the network library. Use when someone has IPUMS MICS extract zips, says "put the IPUMS files in datalib", "new IPUMS vintage", "rebuild the IPUMS .dta", or asks how a vNN_A_IPUMS file was made.
---

# IPUMS MICS extract -> datalib

> Canonical copy: datalib-dev, `.claude/skills/ipums-mics-to-datalib/`. The copy in the cso-toolkit plugin (`plugins/cso-toolkit/skills/ipums-mics-to-datalib/`) mirrors it file for file; change datalib-dev first, then copy.

Turns an IPUMS MICS extract into datalib's archival layout: the original fixed-width `.dat` files with the survey's master data, IPUMS's syntax unchanged, and per survey x unit a generated Stata build file that rebuilds the harmonised `.dta` from them, with a provenance record for every file. Built and piloted on the 6 December 2026 extract (`v04_A_IPUMS`: 237 samples -> 216 surveys, 1,125 `.dta`).

**Use it for:** a new IPUMS MICS extract or vintage; re-building or auditing a `vNN_A_IPUMS` file; explaining how one was made. **Not for:** MICS originals from the MICS website (those are plain deposits into `<S>_v01_M/Data/Original`), IPUMS-International census extracts, or analysis of the harmonised data.

## Rules (all phases)

1. **Builds are local; transfers are separate.** Phases 0-2 write only to local folders, with `${datalib}` set to a local root in the datalib layout. Copying to the network library, and later to the cloud share, are separate processes, each started only on the library owner's explicit approval.
2. **Never overwrite.** `ipumsmics place` refuses a different file at a target (602); `build` refuses an existing output without `replace`; deposits refuse an existing target. Never write into an existing `_vNN_A_IPUMS` folder of an earlier vintage.
3. **Bytes unchanged:** `.dat` files, IPUMS syntax and the delivered zips are copied, never edited. The only change IPUMS's code gets is the one `using` line in the generated build file, and the reverse check proves it.
4. **Judge runs by sentinels and checks,** never by Stata's exit code (`references/stata-execution.md`).
5. **Never print data rows** (what you read goes to the AI service). Names, sizes, hashes, counts are fine. No `.dat`, `.dta`, zip or log in git or any public place.
6. **Pass `vintage()` explicitly** to every `ipumsmics` call, and `extract()` to every `ipumsmics build` (`place` has no `extract()`): the 0.1.0 defaults (`v04`, `2026-12-06`) belong to the first extract.
7. Do not edit tools, do-files or the build root while a build runs; kill only the Stata PIDs you started.

## Checklist

Details and commands for every step: `references/phases.md`.

- [ ] **Plan.** Count what arrived (zips, units, samples, `.dat` = syntax). Next vintage = highest `_vNN_A_IPUMS` in the manifest + 1 (`references/decisions.md` section 5). Write `sample_map.tsv` (ISO2 -> ISO3 + first fieldwork year; record exceptions such as Kosovo = `XKX`, a sample with no matching folder). List open questions for the owner.
- [ ] **Phase 0, verify:** `tools/verify_extract.py fingerprint`, compare with the IPUMS-side record (its 12-hex values are variable-list fingerprints, not zip hashes), write `expected.tsv`, then `verify_extract.py unzip`. Optional: `tools/check_dat_original.py` -> `PROBLEMS: 0`. Gate: all zips PASS.
- [ ] **Tools:** `tools/vendor_cso_toolkit.py fetch` at a pinned cso-toolkit commit, plus `tools/ipumsmics.ado` (0.1.0) in one `ado` folder. Check Stata's Python integration.
- [ ] **Phase 1, pilot** (4 surveys: single-sample, sub-samples, new to IPUMS; all units) into a local pilot root, Stata batch `/e`. Gate: `PILOT_DONE`; re-place copies nothing; rebuild without `replace` -> 602; `tools/check_build.py` exit 0; determinism = same `datasignature` on rebuild (`--snapshot`, then `--baseline`; sha256 is expected to differ); previous-vintage differences explained; runtime estimate. Owner approves the full build.
- [ ] **Phase 2, full build:** `tools/full_build.py prepare` (check `BUILD_PLAN.tsv`), `run` in the background, `status`. Shards x `set processors` <= cores.
- [ ] **Phase 2b, checks:** `tools/check_build.py --prev-root ... --prev-vintage ...`. Gate: 0 failures, output count = plan, every row change against the previous vintage has a reason. Assemble `_reference/ipums_mics/<vNN>_<extract-date>/` (zips, top-level do-files, `ado/`, sample map, verification and check reports).
- [ ] **Stop and hand over.** Report counts, gates and open questions. Phases 3-4 (stage on the library server, re-hash there, deposit with no overwrite, datalib sidecar with the build record merged under `"build"`, manifest rows) and the later cloud copy need the owner's approval and run as separate processes.
- [ ] After deposit: phase 5 (rebuild 3 surveys from the library copy into scratch: same `datasignature`), phase 6 (datalib lists and loads `vNN_A_IPUMS` in Stata, R, Python), phase 7 (retire staging).

## Layout in one look

```
<S>_v01_M/Data/dat/<stem>_<unit>.dat                                original, IPUMS name
<S>_v01_M_<vNN>_A_IPUMS/Programs/ipums_syntax/<stem>_<unit>_mics.do  IPUMS syntax, unchanged
<S>_v01_M_<vNN>_A_IPUMS/Programs/<S>_v01_M_<vNN>_A_IPUMS_<unit>.do   generated build file (+ .provenance.json)
<S>_v01_M_<vNN>_A_IPUMS/Data/Stata/<S>_v01_M_<vNN>_A_IPUMS_<unit>.dta  sub-samples appended (+ dw_save sidecar)
<S>_v01_M_<vNN>_A_IPUMS/Doc/build/<S>_v01_M_<vNN>_A_IPUMS_<unit>.log  written by the build file
```

Id variables: hh `sample serial`; hl `+ lineno`; wm `+ linewm`; ch and fs `+ linech`; mn `+ linemn`; bh `+ linewm linenobh`.

## Tools (`tools/`, see its README)

| Tool | Phase |
|---|---|
| `verify_extract.py` | 0: fingerprint, verify, unzip with sha256 record |
| `check_dat_original.py` | 0: `.dat` holds only source columns; harmonised variables are generated |
| `vendor_cso_toolkit.py` | pinned cso-toolkit copy + `VENDOR.tsv`; verify it |
| `ipumsmics.ado` 0.1.0 | `place` and `build` (Stata) |
| `full_build.py` | 2: parallel batch build, resumable |
| `check_build.py` | 1-2: post-build checks, previous-vintage comparison, determinism |

## References

- `references/decisions.md`: what the `.dat` is, layout, ids, vintage rule, sample mapping and exceptions, provenance records.
- `references/phases.md`: every phase with commands and gates, including the transfer.
- `references/build-file.md`: the generated build file, the reverse check, the three provenance records and the deposit-time merge.
- `references/stata-execution.md`: batch `/e`, sentinels, PIDs, parallel sessions, Python integration, when the Stata MCP server helps and when not.
- `references/cso-toolkit.md`: which cso-toolkit helpers the build uses, how they are vendored, and what else was considered.
- `references/pilot-findings.md`: v04 pilot results and the differences from v03 that are expected.
