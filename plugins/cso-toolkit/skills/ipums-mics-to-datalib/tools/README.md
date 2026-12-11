# Tools

Copies of the tools used to file the IPUMS MICS extract of 6 December 2026 (`v04_A_IPUMS`) into datalib, generalised where the originals hard-coded a machine's paths. The Python tools use the standard library only; run them with `python -I` (on Windows `python`, not `python3`).

| File | Phase | What it does | Relation to the original |
|---|---|---|---|
| `verify_extract.py` | 0 | `fingerprint` a set of zips; `verify` them against an expected table; `unzip` with a sha256 per file (`EXTRACT_RECORD.tsv`, `VERIFY_ZIPS.tsv`) | From `phase0_verify_extract.py`. The expected values were hard-coded; they are now a TSV (`--expected`). A `fingerprint` subcommand was added. Check logic unchanged; reproduces the original's record for `mics_0014.zip` row for row. |
| `check_dat_original.py` | 0 (optional) | Checks, for a set of zips, that `infix` reads only source-named columns, that every labelled non-source variable is generated, that no source column is labelled or overwritten; counts `.dat` files wider than the layout. Exit 1 when `PROBLEMS` > 0 | From the v04 copy; trailing `.dat` columns are now counted, not problems, and the exit code follows `PROBLEMS`. |
| `vendor_cso_toolkit.py` | before 1 | `fetch` the cso-toolkit Stata files from a pinned commit of a cso-toolkit clone into a folder with `VENDOR.tsv`; `verify` such a folder (also accepts the v04 name `VENDOR_cso-toolkit.tsv`) | New. Run against commit `bea3cad` it writes a `VENDOR.tsv` identical to the one the v04 build used. |
| `ipumsmics.ado` | 1-2 | Stata command: `ipumsmics place` (files into the datalib tree, never overwrites, length + CRC checked) and `ipumsmics build` (generates and runs one build do-file per output) | **Version 0.1.0, byte-identical copy** of the one the v04 pilot and full build ran (sha256 `9dabf30c7822d9e31adf75708d78a6a37bbc32c9c7bb1e6c4512f7aecaf52d3d`). Not edited: its defaults `vintage(v04)` and `extract(2026-12-06)` belong to that extract, so always pass both options for any other. |
| `full_build.py` | 2 | `prepare` / `run` / `status`: N parallel Stata batch sessions, resumable, supervised by a log sentinel | From the v04 `full_build.py`. Paths, Stata executable, vintage, extract date, shard count, `set processors` and the cost model are now arguments, stored in `<work>/config.json`. It passes `vintage()` and `extract()` to ipumsmics, checks the vendored files against `VENDOR.tsv` and validates the sample map against the extract. Completion is judged by the `SHARD_DONE` sentinel alone; the original also accepted a log tail with any `r(N);` line plus "end of do-file", which a captured build failure can produce while the shard still runs. A new `prepare` moves the previous round's shard files aside, so an old `SHARD_DONE` cannot make `run` skip a shard, and refuses before copying anything while a shard runs. `_reference/.../ado` gets every file `VENDOR.tsv` lists plus `VENDOR.tsv` itself, so `vendor_cso_toolkit.py verify` works on it. `run` and `status` exit 1 when a build failed. Known limits: `run` restarts a dead shard from its first survey (finished outputs are rebuilt, status rows repeat), and it always passes `replace` and `createmaster`. |
| `check_build.py` | 1-2 | Post-build checks per output; optional comparison with the previous vintage, determinism check against saved sidecars, snapshot of sidecars | From `pilot_check.py`. Vintage and previous vintage are arguments; the `.dta` header (formats 113-115, 117-119) is read with the standard library instead of `pyreadstat`; checks added for the header against the sidecar, the unit's id variables, a missing datasignature and a sidecar that is not valid JSON. The reverse check is recomputed from the files (the stored value is not trusted); a missing `--baseline` sidecar fails; records are read beside the files or, in a deposited library, under `"build"` in the datalib sidecar. |

## Quick use

```sh
# Phase 0: compare with the IPUMS-side record, then unzip
python -I verify_extract.py fingerprint <zip-dir>
python -I verify_extract.py unzip <zip-dir> --expected expected.tsv --out <work>

# Pinned toolkit + ipumsmics in one folder
python -I vendor_cso_toolkit.py fetch --clone <cso-toolkit clone> --rev <commit> --out <ado-dir>
cp ipumsmics.ado <ado-dir>/

# Phase 2: plan, run, watch
python full_build.py prepare --work <work>/full_build --root <local-root> --extract <work>/extract \
    --sample-map sample_map.tsv --vintage v05 --extract-date YYYY-MM-DD \
    --ado-dir <ado-dir> --stata "<path to StataMP-64.exe>" --shards 4 --processors 2
python full_build.py run --work <work>/full_build        # long: start it in the background
python full_build.py status --work <work>/full_build

# Checks
python -I check_build.py <local-root> --vintage v05 --prev-root <root holding v04> --prev-vintage v04 --out report.tsv
```

`expected.tsv` columns: `zip`, `unit`, `samples`, `variables`, `fingerprint` (a prefix of the variable-list fingerprint; see `verify_extract.py`). `sample_map.tsv` needs at least `sample` and `survey_folder`.
