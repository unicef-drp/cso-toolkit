# cso-toolkit in this workflow

cso-toolkit (unicef-drp/cso-toolkit) supplies the Stata helpers the build uses to save outputs with a provenance record. Its handbook holds the rules: <https://unicef-drp.github.io/cso-toolkit/handbook/> (IO contract; Appendix B, the sidecar schema; "Vendoring and updates").

## What the build uses, and how

| Helper | Used by | For |
|---|---|---|
| `dw_save` (1.6) | every generated build file | `isid` on the unit's id variables, then save, then the `<file>.dta.provenance.json` sidecar: `datasignature`, sha256 and UTC time (through Stata's Python), rows and columns, and the caller's metadata (`title`, `producer`, `sources`, `vintage`, pass-through `metadata()`) |
| `dw_mkdir` | `ipumsmics place`, every build file | nested folders (Stata's `mkdir` makes one level) |
| `_dw_py`, `dw_stata_helpers.py` | `dw_save` | the Python side: SHA-256, UTC time, JSON |
| `dw_collaboration` | `dw_save` | resolves the collaboration model; with no `cso_project.yml` it is single-producer and the sidecar keeps the core keys only |

**Vendored, not installed.** The build never uses whatever cso-toolkit happens to be on the adopath:

1. `tools/vendor_cso_toolkit.py fetch --clone <cso-toolkit clone> --rev <commit> --out <ado-dir>` copies the files from that commit's `stata/src/` and writes `VENDOR.tsv` (file, sha256, `unicef-drp/cso-toolkit@<sha>:stata/src/<file>`). v04 pinned `bea3cad` (the `main` merge of 6 Dec 2026; the files are identical on `develop` at that date).
2. `full_build.py prepare` checks every file against `VENDOR.tsv`, then copies them with `ipumsmics.ado` into `${datalib}/_reference/ipums_mics/<vNN>_<extract>/ado/` (+ `VENDOR_cso-toolkit.tsv`).
3. Each generated build file runs `adopath ++` on that folder and stops if `dw_save` is not there, so a rebuild years later uses the same code. Moving to a newer toolkit means a new extract folder (or a deliberate rebuild recorded as such), not a silent update.

`dw_save` is called with no `$dw_mode`: the producer/reviewer contract is a data-warehouse feature and does not apply to building the library. `dw_save` does not mirror files (only the R/Python versions copy to backup locations), which is what this workflow wants: transfers are separate, checked steps.

## Considered, with a recommendation

- **`dw_use` (Stata): worth adding to the checks, not to the build.** On a `.dta` with a sidecar it recomputes the `datasignature` after reading and returns `r(prov_status)` (`match` / `mismatch`) next to `r(prov_datasignature)` and `r(live_datasignature)`. That is the right check for phase 5 (rebuild from the library copy) and for a reader confirming a library file still matches its record. Caveats: its resolution order (local-first, then a canonical fallback driven by data-warehouse globals) is irrelevant here, so pass a full path and `nofallback_canonical`; it is non-blocking, so the caller must test `r(prov_status)`; and after deposit the datasignature sits under `"build"`, which `dw_use` still finds because it scans the sidecar text for the key.
- **`dw_compare` (Stata): useful for a targeted v(NN) vs v(NN-1) review, not as a gate.** It merges two files on an id key and counts added, removed and changed rows and cells, with columns present in one file only listed separately. For IPUMS vintages its output is mostly expected differences: v03 multi-sample surveys held one sub-sample (so other sub-samples show as "added"), v03 carried the pooled union of variables (so many columns are "only in reference"), and IPUMS may recode between releases. Use it on a few surveys where row counts agree, as evidence for the release note; keep `check_build.py`'s row and variable comparison as the routine check.
- **`dw_provenance_diff` / `dw_read_provenance` (R, Python): not useful for these sidecars today.** `dw_provenance_diff` decides `reproduced` / `inputs_changed` / `output_changed` from the sidecars' sha256 and an `inputs` record. Stata's `dw_save` writes no `inputs` record, and a Stata rebuild always changes sha256, so every comparison would end `no_input_record`, "different". The determinism gate is a `datasignature` comparison (`check_build.py --baseline`). It would become useful if `dw_save` gained an `inputs` record (the `.dat` and syntax sha256 are already in `metadata`) and a datasignature-based status.
- **`dw_load_config`: not needed.** It reads the data-warehouse user configuration (`dw_mode`, team folders, the network drive) into globals. The build needs one global, `datalib`, which datalib's own configuration or the do-file sets.
- **`dw_compare` / `dw_use` in the vendored set:** if adopted for the checks, vendor them with the same commit and record them in `VENDOR.tsv`; the build files do not need them.
