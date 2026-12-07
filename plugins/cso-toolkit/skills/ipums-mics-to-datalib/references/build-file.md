# The generated build file and its records

`ipumsmics build <S>, vintage(vNN) extract(YYYY-MM-DD) [units(...)] [replace]` writes, for each unit with `.dat` files in `<S>_v01_M/Data/dat/`, one plain Stata do-file and then runs it. Anyone with Stata 16+ and the global `datalib` set to a library root can rerun that file without ipumsmics or Python.

## Anatomy of `Programs/<S>_v01_M_<vNN>_A_IPUMS_<unit>.do`

1. **Header** (`*!` lines and a comment block): generator and version, when generated, how to regenerate (0.1.0 writes `ipumsmics build <S>, vintage(vNN) replace`, leaving out `extract()` and `units()`: regenerate with `ipumsmics build <S>, vintage(vNN) extract(YYYY-MM-DD) units(<unit>) replace`), the outputs it writes, and per sample: record count, `.dat` bytes and CRC, `.dat` sha256, syntax sha256, `ipums-syntax` version.
2. **Preamble:** stops (198) if `${datalib}` is empty; `adopath ++ "${datalib}/_reference/ipums_mics/<vNN>_<extract>/ado"`; stops (111) if `dw_save` is not found (0.1.0 tests this with `which`, which searches the whole adopath: an installed cso-toolkit would mask a missing `_reference` copy, so check the folder with `tools/vendor_cso_toolkit.py verify` before a rebuild); `dw_mkdir` makes `Doc/build` and `Data/Stata`; opens its own text log `Doc/build/<name>.log` (named log `ipm_build`); prints the Stata version, flavour and OS.
3. **One section per sample**, in sorted stem order:
   - `checksum "${datalib}/<ISO>/<S>/<S>_v01_M/Data/dat/<stem>_<unit>.dat"` and stop (459) unless length and CRC equal the recorded ones;
   - `* ==== BEGIN IPUMS <stem>_<unit>_mics.do ====`, then the IPUMS syntax **byte for byte**, except its one input line: `using "data/<stem>_<unit>.dat"` becomes `using "${datalib}/<ISO>/<S>/<S>_v01_M/Data/dat/<stem>_<unit>.dat"`; then `* ==== END IPUMS ... ====`;
   - `count` and stop (9) unless `_N` equals the `.dat` record count;
   - save to a temporary file in `c(tmpdir)` named after the output and the sample index (distinct per output, so parallel sessions do not collide).
4. **Combine and save:** `use` the first temporary file, `append` the rest, erase them, `compress`, `label data`, `notes _dta` (build file, ipumsmics version, extract, samples), `datasignature set, reset`, then `dw_save` with `idvars()` = the unit's ids, `nocompress`, `title()`, `producer()` (the build file's library-relative path), `sources()` (extract and each `.dat`), `vintage("<vNN>_A_IPUMS")` and `metadata()` (generator, ipums-syntax version, samples, every `.dat` and syntax sha256).
5. **Sentinel:** `display "IPUMSMICS_BUILD_OK <name> N=<_N> k=<c(k)>"`, then `log close ipm_build`. The sentinel is the success signal; the Stata exit code is not.

Every path in the file is `${datalib}`-relative: no machine path is written into it.

## The reverse check

Before running anything, ipumsmics reads the build file back from disk and, for each sample, cuts the text between the BEGIN and END markers, swaps the one changed `using` line back, and compares the result with the syntax file in `Programs/ipums_syntax/`. Any difference stops with 459 and the file is not run. The generator record says `"reverse_check": "passed"` only after this. `tools/check_build.py` does not trust that value: it repeats the comparison on the files as they are now, so an edit made after generation is caught. An agent reviewing a build file can rely on this: the only lines in it that IPUMS did not write are the header, preamble, checks, combine block and sentinel.

## `<build>.do.provenance.json` (schema `ipumsmics.build-file/1`)

Keys: `schema`, `path`, `generated_at`, `generator`, `survey`, `unit`, `adaptation`, `ipums_extract`, `ipums_syntax_version`, `output`, `log`, `idvars`, `toolkit` (the `_reference/.../ado` folder), `reverse_check`, and `samples[]` with `stem`, `ipums_syntax`, `ipums_syntax_sha256`, `dat`, `dat_sha256`, `dat_bytes`, `dat_crc`, `records`, `changed_line_from`, `changed_line_to`. Paths are library-relative.

Known quirk (0.1.0): `generated_at` is Stata's local `c(current_date) c(current_time)` (e.g. `" 6 Dec 2026 23:10:18"`, with a leading space for one-digit days), not ISO-8601 UTC like `dw_save`'s `written_at`.

## `<output>.dta.provenance.json` (cso-toolkit `dw_save.provenance/1`)

Keys: `format` (`"dw_save.provenance/1"`), `path` (**absolute path on the build machine**), `written_at` (ISO-8601 UTC), `user`, `dw_mode` (empty: no mode contract here), `datasignature`, `sha256`, `schema` (`rows`, `cols`), `idvars`, `isid`, `metadata` (`title`, `producer`, `sources`, `vintage`, the pass-through keys, and the `"_end": "true"` trailer). Full schema: cso-toolkit handbook, Appendix B.

- `sha256` and `written_at` come from Stata's Python integration. If Stata cannot load Python, `sha256` is missing from the sidecar and ipumsmics writes `unavailable` for the hashes in the build file header and generator record: `check_build.py` then fails the output. Fix the Python setup and rebuild; never fill hashes in by hand.
- `sha256` changes on every rebuild (Stata stamps the save time into the `.dta`); `datasignature` does not. Reproducibility is judged on `datasignature`.
- `user` and the absolute `path` are build-machine facts: the deposit step rewrites `path`, and nothing from the local sidecar should be published outside the library.

## The build log

`Doc/build/<name>.log` is the full Stata log of the build file. It is large (megabytes for a small survey) because the IPUMS syntax echoes every `replace`. Do not read it whole: search it for `IPUMSMICS_BUILD_OK`, for `^r\([0-9]+\);` (an error) and for `dw_save:` lines. It also records the library root of the build machine, so it is a library file, not something to quote publicly.

## At deposit: one datalib sidecar with a `"build"` key

The library's integrity checks read `<file>.provenance.json` in schema `datalib-provenance/1` (path, format, size, mtime, sha256, integrity status and checks, source, copies). Because the build already wrote a sidecar with that exact name, the deposit must:

1. deposit the file through the library's deposit tool (temp file in the destination, re-hash, compare, rename; never overwrite), which writes the datalib sidecar;
2. merge the build-time record verbatim under `"build"` in that sidecar, rewriting its `path` from the local root to the library path, and write the sidecar atomically.

As of December 2026 the deposit tool writes a fresh sidecar and has no merge option, so step 2 is the transfer script's job (or a new option in the tool). cso-toolkit's Stata `dw_use` finds `datasignature` by a plain text search of the sidecar, so it still reads the value under `"build"`, as long as the sidecar has only one `datasignature` key.
