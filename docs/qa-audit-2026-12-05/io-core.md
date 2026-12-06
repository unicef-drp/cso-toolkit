# QA audit: I/O core unit tests across R, Python and Stata

Code as of `develop` at 8eb2400 (after #285). Read-only audit, 2026-12-05. Every test file in scope was read in full.

## Legend

- **file:line**: the test that checks the behaviour (line of `test_that(` / `def test_` / the `.do` section).
- **—**: the language lacks the function (per `book/_generated/parity-functions.md`, confirmed against the source).
- **MISSING**: the language has the function and the behaviour, but no unit test checks it.
- **MISSING (not impl.)**: the language has the function, but its code does not do this. That is a real gap in behaviour, not only in testing. Listed under "Divergences".
- **n/a**: the language has the function, but this option does not exist there by design (e.g. `dialect` is R-only; Stata `dw_save` writes `.dta` only and always replaces).
- **parity case**: a case in `conformance/cases/*.json` that covers the behaviour (a separate layer; the gap is still listed).

File abbreviations. R files are in `r/tests/testthat/`; the `test-` prefix and `.R` suffix are kept. Python files are in `python/tests/`. Stata files are in `stata/tests/`: `collab` = `test_collab_guards.do`, `helpers` = `test_dw_stata_helpers.py`.

Other test files that touch these functions (found by grep) were also read: `test-dw_project.R`, `test_dw_project.py` (the collaboration guards inside dw_save), `test-dw-verbosity.R` (dw_isid, dw_compare and dw_toolkit_version messages) and `test_dw_stage.py:263-283` (`dw_use(stage=)`). `test-dw_api.R`, `test_dw_api_refresh.py` and `test_dw_deposit.py:193` call dw_save or dw_read_provenance only as a vehicle for API and deposit behaviour (out of scope). `stata/tests/test_indent_guard.do` tests `dw_load_config`, which is outside the I/O core, so it does not appear in these tables.

---

## 1. Per-function tables

### 1.1 dw_save: mode contract, mirrors, overwrite

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Reviewer mode refuses a write under a canonical root (envelope) | test-dw_io-mode-contract.R:24; test-dw_io-save-roundtrip.R:41 | MISSING | MISSING | — |
| Reviewer mode refuses a write under the Z: root | test-dw_io-mode-contract.R:44 | MISSING | MISSING | — |
| Reviewer refusal covers a root set only as `teamsFolderCanonical` | test-dw_io-save-roundtrip.R:41 | MISSING | MISSING (not impl.: the Stata guard checks only `teamsWrkDataCanonical`, `teamsRawDataCanonical` and `dwZDrive`, dw_save.ado:87) | — |
| Reviewer guard respects path boundaries (a sibling folder such as `wrk-canary` is not canonical) | via dw_is_canonical, test-dw_io-canonical.R:23 | via dw_is_canonical, test_dw_is_canonical.py:44 | MISSING (not impl.: bare `strpos(...)==1` prefix, no slash normalisation, dw_save.ado:89) | canonical_paths (R, Py only) |
| `allow_canonical_write` bypasses the reviewer guard | test-dw_io-save-roundtrip.R:60; test-dw_io-canonical-self-mirror.R:34 | MISSING | MISSING | — |
| Producer mode stops when neither Teams nor Z: is configured | test-dw_io-mode-contract.R:63 | MISSING | n/a (no mirrors) | — |
| Producer write fans out to primary + Teams + Z:, with a sidecar at each | test-dw_io-mode-contract.R:82 | MISSING | n/a | — |
| Producer write with Teams only (Z: unmounted) succeeds | test-dw_io-mode-contract.R:115 | MISSING | n/a | — |
| Write straight to the canonical root: no Teams self-copy, no false "Teams mirror FAILED" | test-dw_io-canonical-self-mirror.R:15, :34 | MISSING | n/a | — |
| A mirror copy failure is a warning; the primary is kept | MISSING | MISSING | n/a | — |
| `.gz` suffix carried to the Teams mirror (compress = TRUE, or path already `.gz`) | test-dw_io-compress-mirror.R:18, :48 | MISSING (not impl.: mirrors are worked out before `.gz` is added, dw_io.py ~1003 vs ~1046; see Divergence D3) | n/a | — |
| Overwrite check sees an existing `.gz` mirror | test-dw_io-compress-mirror.R:68 | MISSING (not impl., same cause) | n/a | — |
| `overwrite = FALSE` refuses when the primary exists | test-dw_io-mode-contract.R:141 | MISSING | n/a (always `save, replace`) | — |
| `overwrite = FALSE` refuses when only a mirror exists | test-dw_io-compress-mirror.R:68 (`.gz` case only) | MISSING | n/a | — |
| A refused overwrite leaves the existing deposit's bytes unchanged | MISSING | MISSING | n/a | — |
| Producer overwrite run non-interactively without `force` stops | test-dw_io-save-overwrite-confirm.R:5 | n/a (no `force`; Python replaces without asking: Divergence D2) | n/a | — |
| `force = TRUE` replaces a producer deposit | test-dw_io-save-overwrite-confirm.R:20; test-dw_io-mode-contract.R:175 | n/a | n/a | — |
| Reviewer sandbox re-save is not gated (default overwrite TRUE in reviewer mode) | test-dw_io-save-overwrite-confirm.R:32 | MISSING (not impl.: Python's default `overwrite=False` holds in every mode: Divergence D1) | n/a | — |
| Atomic write: temp file removed and no partial output when the writer fails | MISSING | MISSING | n/a | — |
| Unsupported extension stops with the envelope | MISSING | MISSING | n/a | — |
| Deprecated `mirror_to_z` argument warns and is ignored | MISSING | MISSING | n/a | — |
| Path from `name` + `sector` + `kind` | test-dw_io-save-roundtrip.R:1 | MISSING | n/a (`filename()` + `path()`) | — |
| Stata: `path()` must exist (error 601) | n/a | n/a | MISSING | — |
| Stata: a `.dta` suffix in `filename()` is normalised | n/a | n/a | MISSING | — |
| Stata: `nocompress` | n/a | n/a | MISSING | — |

### 1.2 dw_save: formats, line endings, compression

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| `.csv`, `.tsv` and `.txt` written with LF only, ending in LF | test-dw_save-line-endings.R:23 | test_dw_save_line_endings.py:43 | n/a (`.dta` only) | save_line_endings |
| Gzipped CSV holds LF only | test-dw_save-line-endings.R:36 | test_dw_save_line_endings.py:52 | n/a | save_line_endings |
| Exact bytes, the same on every system | test-dw_save-line-endings.R:46 | test_dw_save_line_endings.py:60 | n/a | save_line_endings |
| A caller's line ending is honoured (`eol` / `lineterminator`) | test-dw_save-line-endings.R:54 | test_dw_save_line_endings.py:66 | n/a | — |
| The sidecar's sha256 is the hash of the LF bytes | test-dw_save-line-endings.R:62 | test_dw_save_line_endings.py:72 | n/a | save_line_endings |
| The gzip header holds no MTIME and no FNAME | test-dw_save-line-endings.R:79 | test_dw_save_line_endings.py:86 | n/a | save_line_endings |
| Two saves of one table give identical `.gz` bytes and sha256 | test-dw_save-line-endings.R:89 | test_dw_save_line_endings.py:97 | n/a | save_line_endings |
| Decompressed `.gz` text equals the uncompressed file's bytes | MISSING | test_dw_save_line_endings.py:107 | n/a | — |
| A caller's `encoding` / `errors` reach the gzip writer | MISSING | test_dw_save_line_endings.py:115 | n/a | — |
| A path ending in `.gz` turns compression on | test-dw_io-gzip.R:6 (gzip magic) | test_dw_save_line_endings.py:52 (implicit: `gzip.decompress` fails on plain bytes) | n/a | — |
| `compress = TRUE` appends `.gz` | test-dw_io-gzip.R:21 | MISSING | n/a | — |
| A plain `.csv` stays uncompressed | test-dw_save-line-endings.R:46 (exact bytes); test-dw_io-gzip.R:30 is weak (see 4.1) | test_dw_save_line_endings.py:60 | n/a | — |
| `dialect = "base"` on `.csv` is byte-identical to `write.csv` | test-dw_io-dialect.R:18 | n/a | n/a | — |
| `dialect = "base"` on `.tsv` is tab-separated | test-dw_io-dialect.R:40 | n/a | n/a | — |
| `dialect = "base"` with `compress = TRUE` stops with the envelope | test-dw_io-dialect.R:62 | n/a | n/a | — |
| An unknown dialect stops | test-dw_io-dialect.R:77 | n/a | n/a | — |
| Quotes survive repeated save/use round trips with no growth | test-dw_io-csv-quotes.R:22 | MISSING | n/a | io_edge_values |
| Multi-sheet xlsx write (list / dict of frames) | MISSING | MISSING | n/a | — |

### 1.3 dw_save: quality contract and provenance sidecar

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Duplicate `isid` keys stop with the dw_isid envelope | test-dw_io-save-roundtrip.R:28 | MISSING | MISSING | save_isid_duplicate |
| Duplicate `isid` keys: no file and no sidecar written | MISSING | MISSING | MISSING | save_isid_duplicate (`file_written: false`) |
| A sidecar is written, and its sha256 is the file's | test-dw_io-save-roundtrip.R:20 (exists); test-dw_save-line-endings.R:62 (sha) | test_dw_save_line_endings.py:72 | collab:63-72 (`sha_ok`) | provenance_sidecar |
| Single-producer sidecar has exactly today's key set | test-dw_project.R:81 | test_dw_project.py:111 | partial: collab:73 (no `collaboration` key only) | provenance_sidecar (shared keys) |
| Sidecar `written_at` is ISO-8601 UTC (`+0000`) | MISSING (only `dw_session_start`, test-dw_project.R:38, and `takeover$at`, :316) | MISSING (same, test_dw_project.py:75, :202) | collab:74-75; helpers:30 | — |
| A failed sidecar write warns (envelope) and keeps the primary | test-dw_io-provenance-failure.R:5 | MISSING (code at dw_io.py:818) | MISSING | — |
| `provenance = FALSE` / `nosidecar` writes no sidecar | MISSING (used, never asserted) | MISSING | MISSING | — |
| Sidecar copied to the Teams and Z: mirrors | test-dw_io-mode-contract.R:110-112 | MISSING | n/a | — |
| Metadata JSON escaping (quotes, backslashes, newlines) | MISSING | MISSING | MISSING (hand-written JSON writer, `_dwsave_jsonesc`, #190) | provenance_sidecar (basic values only) |
| Stata without its Python: no sha256, local date | n/a | n/a | MISSING | provenance_sidecar note |

### 1.4 dw_save: collaboration guards (cso_project.yml)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| No cso_project.yml means single-producer | test-dw_project.R:31 | test_dw_project.py:71 | collab:63-68 | collab_project_file |
| The file is found by walking up; the model is cached until refresh | test-dw_project.R:42 | test_dw_project.py:78 | MISSING | collab_project_file |
| The walk stops at the repository root | test-dw_project.R:57 | test_dw_project.py:90 | MISSING | collab_project_file |
| An unknown model or schema stops (envelope) | test-dw_project.R:65 | test_dw_project.py:97 | collab:156-161 (rc only) | collab_project_file |
| A follow-on write over another producer's output only prints a note | test-dw_project.R:93 | test_dw_project.py:121 | collab:115-119 (no error only; note not checked) | — |
| Lineage fields after a follow-on write (`previous_*`, `git_*`, order) | test-dw_project.R:103-110 | test_dw_project.py:130-136 | MISSING | — |
| The first write records null `previous_*` | test-dw_project.R:113 | test_dw_project.py:139 | MISSING | — |
| An out-of-band change stops; the file is untouched | test-dw_project.R:125 | test_dw_project.py:148 | collab:77-92 (rc 459, `_N==5`); helpers:69 | collab_out_of_band |
| The out-of-band message carries the envelope and the takeover fix | test-dw_project.R:135-137 | test_dw_project.py:156-158 | MISSING (rc only) | collab_out_of_band (envelope) |
| The guards also apply in producer mode | test-dw_project.R:142 | test_dw_project.py:162 | MISSING | — |
| A concurrent write by another user stops | test-dw_project.R:158 | test_dw_project.py:173 | collab:99-110; helpers:79 | — |
| The same user re-writing in the session is not concurrent | test-dw_project.R:171 | test_dw_project.py:183 | helpers:85 | — |
| A write that arrived through git (committed, unmodified) is not concurrent | test-dw_project.R:197 | test_dw_project.py:381 | collab:121-134; helpers:91 | — |
| The same write, untracked or modified after the commit, is concurrent | test-dw_project.R:208 | test_dw_project.py:392 | collab:135-139 (modified only); helpers:102 | — |
| Different line endings only: not out-of-band (a note) | test-dw_project.R:228 | test_dw_project.py:406 | n/a (binary .dta) | — |
| An LF checkout of a CRLF output passes the preflight | test-dw_project.R:245 | test_dw_project.py:420 | n/a | — |
| A real change in a CRLF checkout is still out-of-band | test-dw_project.R:259 | test_dw_project.py:432 | n/a | — |
| Binary formats get no line-ending leniency | test-dw_project.R:272 | test_dw_project.py:442 | n/a | — |
| EOL-variant hashes are the LF and CRLF forms | MISSING (Python's test says "same bytes as the R test"; R has none) | test_dw_project.py:448 | n/a | — |
| User fallback: USERNAME, then LOGNAME, USER, then the system user | test-dw_project.R:279 | test_dw_project.py:457 (no system-user step) | helpers:106 (LOGNAME only; the helper has no system-user step) | — |
| On mac/Linux (no USERNAME) the sidecar records the user and the guard fires | test-dw_project.R:291 | test_dw_project.py:468 | MISSING | — |
| `takeover` overrides the guards and is recorded (user, at, overrode, previous_sha256) | test-dw_project.R:304 | test_dw_project.py:190 | collab:94-97, 111-113 (`overrode` and key presence only) | collab_out_of_band (`takeover_written`) |
| Reviewer sandbox writes skip the guards; lineage still recorded | test-dw_project.R:323 | test_dw_project.py:208 | collab:141-154 (no error only); helpers:76 | — |
| A baselined sidecar suppresses the "last written by" note | test-dw_project.R:390 | test_dw_project.py:262 | helpers:86-87 | collab_project_file |
| No sidecar or no file: nothing fires | implicit, test-dw_project.R:113 | implicit, test_dw_project.py:139 | helpers:61 | — |
| Stata: a multi-producer write without Stata's Python stops (cannot be guarded) | n/a | n/a | MISSING | — |

### 1.5 dw_use

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| CSV save/use round trip | test-dw_io-save-roundtrip.R:1 | test_dw_save_line_endings.py:127 | MISSING | io_roundtrip_csv, io_roundtrip_dta |
| Edge values survive (NA, embedded comma and quotes) | test-dw_save-line-endings.R:101 | test_dw_save_line_endings.py:127 | MISSING | io_edge_values |
| A doubled quote in a quoted CSV field reads as one quote | test-dw_io-csv-quotes.R:9 | MISSING | MISSING | io_edge_values |
| TSV unescaped too; `quote = ""` opts out | test-dw_io-csv-quotes.R:34 | MISSING | n/a | — |
| Parquet with no `cols` returns all columns | test-dw_io-cols-lenient.R:7 | MISSING | n/a | — |
| `.dta` with no `cols` returns all columns | test-dw_io-cols-lenient.R:27 | MISSING | MISSING | io_roundtrip_dta (implicit) |
| Explicit `cols` respected | test-dw_io-cols-lenient.R:46 | MISSING | MISSING (`cols()`) | — |
| `cols_lenient` intersects with the schema (parquet, csv) | test-dw_io-cols-lenient.R:59, :76 | n/a (no `cols_lenient`) | n/a | — |
| `cols_lenient` with no match warns and reads everything | test-dw_io-cols-lenient.R:92 | n/a | n/a | — |
| `sheet = NULL` reads every xlsx sheet into a named list | test-dw_io-xlsx-multisheet.R:4 | MISSING (`sheet` passes through to pandas; unverified) | n/a | — |
| By default only the first sheet is read | test-dw_io-xlsx-multisheet.R:28 | MISSING | n/a | — |
| Reviewer read prefers the Teams copy over the local one | test-dw_io-mode-contract.R:182 | MISSING | MISSING | — |
| Reviewer fallback to the local copy warns (provenance) | test-dw_io-mode-contract.R:206 | MISSING | MISSING | — |
| Reviewer read stops when the file is missing everywhere | test-dw_io-mode-contract.R:231 | MISSING | MISSING | — |
| Producer read: local first, then canonical | MISSING | MISSING | MISSING | — |
| An explicit canonical or Z: path is read in place (no sandbox remap) | MISSING | MISSING | MISSING | — |
| Z: integrity check inside dw_use (size / sha256; warns, does not stop) | MISSING | MISSING | MISSING | verify_z_mirror (tests dw_verify_z, not dw_use's call) |
| An invalid `verify_z` value stops | MISSING | MISSING | MISSING (error 198) | — |
| `stage = TRUE` reads the staged copy; `dw_autostage`; `stage = FALSE` overrides | MISSING | test_dw_stage.py:263, :269, :275, :281 | n/a | stage_lifecycle (dw_stage) |
| URL with an empty allowlist is refused | test-dw_io-remote-freeze.R:5 | MISSING | — (no URL freeze) | unicef_allowlist (matching only) |
| URL not matching the allowlist is refused | test-dw_io-remote-freeze.R:16 | MISSING | — | unicef_allowlist (matching only) |
| Reviewer mode refuses to fetch an unfrozen URL | test-dw_io-remote-freeze.R:26 | MISSING | — | — |
| A URL already frozen on disk is read from the cache | test-dw_io-remote-freeze.R:42 | MISSING | — | — |
| Download-and-freeze writes the remote provenance sidecar | MISSING | MISSING | — | — |
| Frozen-root tiers: `dw_frozen_root` > `githubFolder/_frozen` > `getwd()/_frozen` | test-dw_io-frozen-root.R:4, :12, :20, :29 | MISSING | — | — |
| The missing-frozen-copy error names the resolution tier | test-dw_io-frozen-root.R:35 | n/a (Python's message does not name the tier) | — | — |
| Frozen-root fallback notice fires once per session; silent when set explicitly | test-dw_io-frozen-root.R:64, :77 | n/a (no notice) | — | — |
| Default UNICEF allowlist: non-empty, anchored, admits unicef-drp, rejects others, composes with extras | test-dw_io-default-allowlist.R:4-50 | test_dw_aliases_and_root.py:62 (exact tuple only) | — | unicef_allowlist |

### 1.6 dw_isid

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Passes on unique keys | test-dw_io-isid.R:1 | MISSING | — | isid_keys |
| Passes on an empty data frame | test-dw_io-isid.R:6 | MISSING | — | isid_keys |
| Passes on composite keys | test-dw_io-isid.R:11 | MISSING | — | — |
| Duplicates stop with the envelope | test-dw_io-isid.R:20 | MISSING | — | isid_keys |
| A key column missing from the data stops and names it | test-dw_io-isid.R:29 | MISSING | — | isid_keys |
| NA keys count as duplicates | MISSING | MISSING | — | isid_keys |
| Verbosity: "OK" message, `verbose = FALSE` silent, `debug` traces | test-dw-verbosity.R:40 | n/a (no verbose parameter) | — | — |

### 1.7 dw_merge

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Left join keeps the left row order | MISSING | MISSING | — | merge_cardinality |
| `using` can be a path (read through dw_use) | MISSING | MISSING | — | merge_cardinality |
| Warns on each side whose duplicates contradict `how` | MISSING | MISSING | — | merge_cardinality |
| An unknown `how` is refused | MISSING | MISSING | — | merge_cardinality |

### 1.8 dw_compare / dw_diff_profile

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| `diagnose = TRUE` profiles columns, magnitude, keys, added, removed and text | test-dw_compare-diagnose.R:18 | test_dw_compare_diagnose.py:26 | — (no profile) | compare_diagnose |
| Without `diagnose` the result keeps its four elements | test-dw_compare-diagnose.R:34 | test_dw_compare_diagnose.py:41 | n/a (r() results) | — |
| No difference gives an empty profile | test-dw_compare-diagnose.R:39 | test_dw_compare_diagnose.py:46 | — | — |
| `write_report_to` writes `<label>_profile.txt` | test-dw_compare-diagnose.R:46 | test_dw_compare_diagnose.py:51 | MISSING (`report()` writes its own report) | — |
| Reviewer mode: a sandbox path remapped to the canonical file stops; passing data in memory works | test-dw_compare-diagnose.R:54 | test_dw_compare_diagnose.py:57 | n/a (reads paths as given) | — |
| The same path twice stops; two files compare | test-dw_compare-diagnose.R:71 | test_dw_compare_diagnose.py:72 | MISSING | compare_same_file |
| Added / removed / changed counts with tolerance | test-dw_io-compare-degenerate.R:43 (changed only) | MISSING | MISSING | compare_counts |
| Numeric tolerance (a change within tolerance is not counted) | MISSING | MISSING | MISSING | compare_counts |
| String normalisation folds "", "NA", "N/A", "NULL", "." | MISSING | MISSING | MISSING | — |
| No `by` column common to both sides stops | MISSING | MISSING | MISSING | — |
| Empty reference warns; all rows reported added | test-dw_io-compare-degenerate.R:4 | MISSING (not impl.) | MISSING (not impl.) | — |
| Empty current warns; all rows reported removed | test-dw_io-compare-degenerate.R:17 | MISSING (not impl.) | MISSING (not impl.) | — |
| A missing reference path is treated as a first deposit (warn) | test-dw_io-compare-degenerate.R:30 | MISSING (not impl.: dw_use raises) | MISSING (not impl.: error 601) | — |
| A normal comparison gives no warning | test-dw_io-compare-degenerate.R:43 | MISSING | MISSING | — |
| Both sides empty/NULL stops | test-dw_io-compare-degenerate.R:56 | MISSING | MISSING | — |
| Verbosity: `verbose = FALSE` silent, `debug` traces | test-dw-verbosity.R:48 | n/a | n/a | — |
| `dw_diff_profile()` called directly on a compare result | MISSING | MISSING | — | compare_diagnose (through dw_compare) |

### 1.9 Provenance readers: dw_read_provenance / dw_provenance_diff

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Reads the sidecar from the output path or the sidecar path; inputs come back as a frame | test-dw_provenance.R:18 | test_dw_provenance.py:35 | — | provenance_diff_status |
| No sidecar returns NULL / None | test-dw_provenance.R:29 | test_dw_provenance.py:44 | — | — |
| An invalid sidecar stops with the envelope | test-dw_provenance.R:34 | test_dw_provenance.py:48 | — | — |
| Same inputs, same data: `reproduced` | test-dw_provenance.R:41 | test_dw_provenance.py:54 | — | provenance_diff_status |
| Same inputs, different data: `output_changed` + warning envelope; `warn = FALSE` silences | test-dw_provenance.R:53 | test_dw_provenance.py:62 | — | provenance_diff_status |
| Inputs added, removed and changed are listed | test-dw_provenance.R:67 | test_dw_provenance.py:75 | — | provenance_diff_status |
| No previous sidecar: `first_run`, same_output NA/None | test-dw_provenance.R:84 | test_dw_provenance.py:88 | — | provenance_diff_status |
| No input record: `no_input_record`, outputs still compared | test-dw_provenance.R:93 | test_dw_provenance.py:94 | — | provenance_diff_status |
| A current output with no sidecar stops with the envelope | test-dw_provenance.R:104 | test_dw_provenance.py:102 | — | — |

### 1.10 File-hash helper (R `.dw_sha256_file`, Python `_sha256_file`, Stata helper `sha256_file`)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Same hash as the reference for binary, CRLF and empty files; known values | test-dw_sha256_file.R:39 | test_sha256_file.py:46 | helpers:30, :39 | file_sha256 |
| Hashed byte for byte: CRLF and LF differ | test-dw_sha256_file.R:53 | test_sha256_file.py:54 | helpers:54 | file_sha256 |
| A path with a space and a non-ASCII character | test-dw_sha256_file.R:61 | test_sha256_file.py:58 | MISSING | — |
| Large files / block boundaries hash correctly | test-dw_sha256_file.R:77 (size switch) | test_sha256_file.py:75 | helpers:47 (over 1 MiB) | — |
| R only: hashed as bytes, not through `digest(file =)` | test-dw_sha256_file.R:71 | n/a | n/a | — |
| A missing file and a folder raise | test-dw_sha256_file.R:86 | test_sha256_file.py:81 | helpers:55-58 | file_sha256 |
| No warning on local files | test-dw_sha256_file.R:97 | test_sha256_file.py:88 | MISSING | — |
| Only the helper hashes files in the package | test-dw_sha256_file.R:131, :143 | test_sha256_file.py:68, :113 | MISSING (nothing checks that dw_save.ado hashes only through the helper) | — |
| R only: every `file.info()` call skips the owner lookup | test-dw_sha256_file.R:136 | n/a | n/a | — |

### 1.11 Canonical-path logic

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| dw_is_canonical: no roots set means FALSE | test-dw_io-canonical.R:1; test-dw-is-canonical.R:66 | test_dw_is_canonical.py:33 | — | canonical_paths |
| The root itself is canonical | test-dw_io-canonical.R:6; test-dw-is-canonical.R:48 | test_dw_is_canonical.py:37 | — | canonical_paths |
| Descendants of the Wrk / Raw canonical roots | test-dw_io-canonical.R:11; test-dw-is-canonical.R:30, :36 | test_dw_is_canonical.py:37 | — | canonical_paths (Wrk only) |
| Descendants of `teamsFolderCanonical` | test-dw-is-canonical.R:42 | MISSING | — | — |
| A sibling with a shared prefix is not canonical | test-dw_io-canonical.R:23; test-dw-is-canonical.R:54 | test_dw_is_canonical.py:44 | — | canonical_paths |
| A trailing slash on the root | test-dw_io-canonical.R:30 | test_dw_is_canonical.py:44 | — | — |
| The Z: root (`dwZDrive`) is canonical; its sibling is not | test-dw_io-canonical.R:39 | test_dw_is_canonical.py:51 | — | canonical_paths |
| The OneDrive-synced Teams library (forward slashes) | test-dw-is-canonical.R:8 | test_dw_is_canonical.py:62 | — | canonical_paths |
| The same, with backslashes | test-dw-is-canonical.R:13 | test_dw_is_canonical.py:62 | — | — |
| A similar OneDrive folder (`060.DW-MASTER-copy`) is not canonical | MISSING | test_dw_is_canonical.py:66 | — | canonical_paths |
| A repo-local path is not canonical | test-dw-is-canonical.R:18 | test_dw_is_canonical.py:33 | — | canonical_paths |
| Drive-letter case or relative-path variants | MISSING | MISSING | — | — |
| dw_root returns each kind's root; the default is `wrk` | MISSING | test_dw_aliases_and_root.py:42 | — | root_resolve_paths |
| dw_root returns NULL / None for an unset root | MISSING | test_dw_aliases_and_root.py:51 | — | root_resolve_paths |
| dw_root refuses an unknown kind | MISSING | test_dw_aliases_and_root.py:57 | — | — |
| dw_resolve_path from name + sector + kind | test-dw_io-paths.R:1 | MISSING | — | root_resolve_paths |
| dw_resolve_path with a vintage subfolder | test-dw_io-paths.R:9 | MISSING | — | root_resolve_paths |
| dw_resolve_path from a literal subpath | test-dw_io-paths.R:17 | MISSING | — | root_resolve_paths |
| dw_resolve_path collapses repeated slashes | test-dw_io-paths.R:25 | MISSING | — | — |
| dw_resolve_path: an unset root stops (envelope) | test-dw_io-paths.R:31 | MISSING | — | root_resolve_paths |
| dw_resolve_path: no path and no name stops (envelope) | test-dw_io-paths.R:43 | MISSING | — | root_resolve_paths |
| dw_resolve_path: an unknown kind stops | test-dw_io-paths.R:50 | MISSING | — | root_resolve_paths |
| dw_verify_z: match_size, size_mismatch, z_missing, no_z_mirror, match/mismatch sha256, Z: unavailable, bad `compare` | MISSING (all) | MISSING (all) | — | verify_z_mirror |
| Remote mirrors: a canonical primary gets no separate Teams mirror | test-dw_io-canonical-self-mirror.R:15 | MISSING (contract differs: Python returns teams = primary: Divergence D4) | — | — |
| Z: mirror path keeps a UNC root's leading `//` (#225) | MISSING | test_unc_mirror_paths.py:32 | — | — |
| Teams mirror path keeps a UNC canonical root | MISSING | test_unc_mirror_paths.py:37 | — | — |
| Remote mirrors end to end (Teams + Z: from a repo-local path) | MISSING | test_unc_mirror_paths.py:42 | — | — |
| `_join_under` joins with one slash (drive root, UNC, empty rel) | n/a | test_unc_mirror_paths.py:55 | — | — |
| The Z: mirror path respects the `teamsFolderCanonical` boundary (sibling not mapped) | MISSING (code uses bare `startsWith`, dw_io.R:667) | MISSING (code uses bare `startswith`, dw_io.py:355) | — | — |

### 1.12 Git timeout (dw_save's git calls)

| behaviour | R | Python | Stata (helper) | parity case |
|---|---|---|---|---|
| Default 60 s; CSO_GIT_TIMEOUT positive number; fractions round up; bad values fall back to 60 | test-dw_git_timeout.R:40 | test_git_timeout.py:24 | helpers:116 | — |
| The value "nan" falls back to 60 | MISSING | test_git_timeout.py:34 | helpers:126 | — |
| The git calls pass the timeout | test-dw_git_timeout.R:28 (static) | test_git_timeout.py:39 (mock) | helpers:131 | — |
| A timeout counts as "not settled" (fail closed), checked on every OS | MISSING (only G3, skipped on Windows) | test_git_timeout.py:54 | helpers:145 | — |
| A timeout gives empty git info | test-dw_git_timeout.R:70 (non-Windows only) | test_git_timeout.py:61 | helpers:150 | — |
| A real hanging git is given up on within the bound | test-dw_git_timeout.R:57 (non-Windows) | test_git_timeout.py:65 (non-Windows) | MISSING | — |

### 1.13 dw_* aliases, version stamp, pipe binding

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Each `dw_` alias is the same object as the bare name (10 pairs) | test-dw_aliases.R:3, :8; test-dw_aliases-v045.R:5-40 | test_dw_aliases_and_root.py:30 | — | — |
| Each alias is exported (NAMESPACE / `__all__`) | MISSING (see 4.4) | test_dw_aliases_and_root.py:38 | — | — |
| dw_toolkit_version returns the package version | test-dw_io-mode-contract.R:20 (pinned literal) | MISSING (unit) | — | toolkit_version_stamp |
| dw_toolkit_version is silent unless `debug` | test-dw-verbosity.R:61 | n/a | — | — |
| `%>%` is bound in the installed package and is magrittr's | test-standalone-pipe-binding.R:4 | — | — | — |
| The standalone-source pipe guard (aggregate_data_v2.R) | test-standalone-pipe-binding.R:15, :35 (weak, see 4.3) | — | — | — |

**Counts** (counted from the tables above): 194 behaviour rows.

| | tested (incl. partial / implicit) | MISSING | of which not impl. | — | n/a |
|---|---|---|---|---|---|
| R | 147 | 41 | 0 | 0 | 6 |
| Python | 90 | 82 | 6 | 2 | 20 |
| Stata | 25 | 49 | 5 | 67 | 53 |

---

## 2. Gaps, ranked by risk

High risk means a guard, refusal or data-loss behaviour has no test. Low risk means a message wording or convenience behaviour. Each line names the test that would close the gap.

### High

1. **Stata dw_save reviewer guard: no test at all, and the code is weaker than R and Python.** The guard is a bare prefix `strpos`: it does not cover `teamsFolderCanonical` or the OneDrive library, and it does not normalise backslashes. Test: in `collab`-style `.do`, set `$dw_mode reviewer` and temporary `$teamsWrkDataCanonical`, `$dwZDrive` and `$teamsFolderCanonical` roots. Assert that dw_save into each gives rc 459 with no file written, that `allow_canonical_write` succeeds, and that a sibling `root-canary` folder is not refused.
2. **Python dw_save reviewer guard: no unit test or parity case** for refusing canonical and Z: writes, or for `allow_canonical_write`. Test: port test-dw_io-mode-contract.R:24, :44 and test-dw_io-save-roundtrip.R:41, :60 to pytest (expect `PermissionError`, envelope, no file). Better still, add a parity case `reviewer_refuses_canonical_write` for R and Python, plus Stata once gap 1 is fixed.
3. **Python `.gz` mirror suffix (#25): untested, and the code appears to have the bug R fixed.** `_dw_remote_mirrors(path)` runs before `.gz` is added, so compressed bytes land at `canonical/…/out.csv`, and the overwrite gate misses an existing `out.csv.gz` mirror. *Checked by running it (see README): the overwrite gate does refuse a second compressed save, because the primary `.csv.gz` exists; the bug is that the Teams mirror receives the gzip bytes under the bare `.csv` name. An existing `.gz` mirror with no primary is not seen by the gate, but it is not overwritten either (the bare name is written beside it).* Test: port test-dw_io-compress-mirror.R:18, :48, :68.
4. **Python overwrite gate: untested.** `overwrite=False` should refuse when the primary, the Teams mirror or the Z: mirror exists. Test: port test-dw_io-mode-contract.R:141, plus a case where only the mirror exists. Expect `FileExistsError`, with the existing bytes unchanged.
5. **A refused overwrite is never checked to leave the deposit intact, in either R or Python.** test-dw_io-save-overwrite-confirm.R:5 and test-dw_io-mode-contract.R:141 assert only the error. Test: read the file's bytes (or sha256) before the refused call and assert they are identical after it.
6. **Python producer pre-flight and fan-out: untested.** The hard stop with no mirrors, the writes to Teams and Z: with sidecars, and the Teams-only write. Test: port test-dw_io-mode-contract.R:63, :82, :115 with temporary roots and `dw_z_available` pinned.
7. **Reviewer network-first read in Python and Stata dw_use: untested.** Prefer Teams over a stale local copy, warn on local fallback, stop when the file is missing everywhere. A regression here silently feeds stale data to a review. Test: port test-dw_io-mode-contract.R:182, :206, :231 to pytest, and write a `.do` with `$dw_mode reviewer` (expect value 42 from Teams, then a warning, then rc 601).
8. **Python remote-URL freeze guards: no unit test.** Empty allowlist refused, non-matching URL refused, reviewer mode refuses to fetch an unfrozen URL, a frozen cache is read. The parity case unicef_allowlist covers pattern matching only. Test: port test-dw_io-remote-freeze.R:5-59, with the frozen cache set up on disk and no network.
9. **dw_save with duplicate `isid` keys should write no file and no sidecar.** No unit test checks this in any language; the parity case save_isid_duplicate covers all three. Test: extend test-dw_io-save-roundtrip.R:28 with `expect_false(file.exists(...))` for the file and its sidecar, and add the same to Python and a `.do`.
10. **Stata collaboration guards are only partly checked.** Nothing checks the lineage values after a follow-on write, null `previous_*` on the first write, the takeover user, time and `previous_sha256`, the guards in producer mode, the refusal of a multi-producer write without Python, or the envelope text. Test: extend test_collab_guards.do, using `_sidecar` to read the `previous_*`, `takeover.user` and `takeover.at` fields, and add a section with `$dw_mode producer`.

### Medium-high

11. **Python dw_save sidecar-failure warning: untested.** Test: port test-dw_io-provenance-failure.R:5, with metadata holding a non-JSON-serialisable object. Expect a `UserWarning` with the envelope, and the primary file present.
12. **dw_compare degenerate inputs: R-only behaviour.** Python and Stata neither warn nor handle an empty side, and a missing reference raises (Python) or gives error 601 (Stata) instead of a first-deposit warning. Test: implement, then port test-dw_io-compare-degenerate.R:4-56 to pytest and a `.do`. Or record the divergence in a parity case.
13. **Stata sidecar JSON escaping: no Stata unit test** (the hand-written `_dwsave_jsonesc`; regression #190). Test: dw_save with `title()` and `sources()` holding a quote, a backslash and a newline, then `json.load` the sidecar in `python:` and compare the values.
14. **dw_verify_z: no unit test in R or Python** (the parity case verify_z_mirror only). Test: in each language, write a Teams file and its Z: copy (same size, one byte different) and assert match_size, then sha256_mismatch; then z_missing, no_z_mirror, and a stop on a bad `compare`.
15. **The Z: integrity check inside dw_use: untested in all three.** Test: a canonical read with a Z: copy of a different size; expect a warning and the read still completing (R, Python and Stata `verify_z(size)`).
16. **dw_merge: no unit tests in R or Python** (the parity case merge_cardinality only). Test: the four parity checks as unit tests: left order kept, `using` from a path, a warning per side for each `how`, an unknown `how` refused.
17. **Collaboration-guard timeout fail-closed in R is only checked on non-Windows** (test-dw_git_timeout.R:57 is skipped on Windows). Test: mock `system2` with `local_mocked_bindings` so that it returns status 124 or errors, and assert that `.dw_git_settled()` is FALSE on every OS, as Python's test_git_timeout.py:54 does.
18. **dw_isid in Python: no unit tests; NA keys as duplicates untested in both languages at unit level** (the parity case isid_keys covers them). Test: port test-dw_io-isid.R:1-36 to pytest, and add an NA-key case to both.
19. **Python dw_is_canonical with a `teamsFolderCanonical`-only root: untested** (no parity case either). Test: add `roots(teamsFolderCanonical="/data/can")` to test_dw_is_canonical.py.
20. **Sidecar `written_at` format is untested in R and Python**, though the concurrent-write guard parses it (Stata tests it). Test: assert `^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\+0000$` on `written_at` after a plain dw_save.

### Medium

21. **Z: mirror-path boundary.** R's `.dw_z_mirror_path` and Python's `_dw_z_mirror_path` both use a bare prefix match, so a sibling of `teamsFolderCanonical` would map into Z:. Test: a canonical root `/t/DW` and a path `/t/DW-old/x.csv` should give NA / None.
22. **R UNC mirror paths (#225 analogue): untested.** Test: mock `.normalize_for_comparison` and `normalizePath` (or use plain strings) as in test_unc_mirror_paths.py:32-42, and assert that the leading `//` survives.
23. **R `dw_use(stage =)` and `dw_autostage`: untested** (Python has four tests). Test: port test_dw_stage.py:263-283.
24. **A mirror copy failure warns and keeps the primary (R and Python).** Test: point the Teams canonical root at a read-only folder or a file in place of a directory; expect a "Teams mirror FAILED" warning, and the primary and its sidecar present.
25. **Stata dw_compare unit tests**: a missing file (601), no common idvars (198), tolerance, `report()` output, `r(col_changed)`. Test: a `.do` that builds two small .dta files.
26. **Stata dw_use options**: an invalid `verify_z` (198), `cols()`, `nofallback_canonical`, producer canonical fallback. Test: a `.do` with temporary globals.
27. **dw_compare numeric tolerance and string NA-folding, in all three.** Test: a change of 1e-10 is not counted; `"NA"` against `""` is not a change.
28. **Atomic write cleanup (R and Python).** Test: make the writer fail (an unsupported object for `.xlsx`, say); assert that no `.tmp` and no target file remain.
29. **The remote-mirrors contract for a canonical primary (Python).** Test: assert `_dw_remote_mirrors(canonical_path)["teams"]` is None. That needs the code aligned with R first: see D4.

### Low

30. Python dw_resolve_path unit tests (the parity case covers them): port test-dw_io-paths.R:1-59.
31. R dw_root unit tests (the parity case covers them): port test_dw_aliases_and_root.py:42-59.
32. Unsupported-extension error in dw_save (R and Python): `dw_save(df, "x.foo")` should stop with the envelope.
33. Python doubled quotes and TSV unescaping (io_edge_values covers quotes): port test-dw_io-csv-quotes.R:9-41.
34. Python xlsx `sheet=None` and default first sheet: port test-dw_io-xlsx-multisheet.R.
35. Python dw_use: parquet/dta with no `cols`, explicit `cols`: port test-dw_io-cols-lenient.R:7-57.
36. Python frozen-root tier resolution: port test-dw_io-frozen-root.R:4-29 against `_dw_frozen_root()`.
37. R: decompressed `.gz` equals the uncompressed bytes, and encoding reaches the gz writer (Python L9, L10): port.
38. R: exact EOL-variant hashes (Python test_dw_project.py:448 cites an R twin that does not exist): add `.dw_sha256_eol_variants()` on `"a\r\nb\nc"`.
39. `provenance = FALSE` / `nosidecar` writes no sidecar (all three).
40. R alias export check: `expect_true("dw_aggregate_data" %in% getNamespaceExports("csotoolkit"))` for each pair.
41. Python dw_toolkit_version unit test (the parity case covers it).
42. Stata hash helper: a non-ASCII path, no warnings, and a static check that dw_save.ado hashes only through `sha256_file`.
43. Stata helper: `current_user()` OS fallback (absent; R falls back to `Sys.info()`); a real hanging-git test.
44. R `.dw_git_timeout()` with `"nan"`.
45. `dw_diff_profile()` called directly (R and Python).
46. The deprecated `mirror_to_z` argument warns (R and Python).
47. Stata dw_save: `path()` must exist (601), `.dta` suffix normalisation, `nocompress`, the no-Python sidecar.
48. dw_is_canonical with drive-letter case or relative-path variants (R and Python).

---

## 3. Contradictions

**No case found where two languages' tests assert different results for the same input.** Where R and Python both test a behaviour, they agree. For example, `same_output` is NA in R (test-dw_provenance.R:90) and None in Python (test_dw_provenance.py:91); takeover absent is `expect_null` in R and `not in` in Python; a failed git info is NA in R, `None` in Python and `""` in the Stata helper. Each is the language's own null.

The contradictions are between **a test in one language and the code (untested) in another**: the other language's tests would fail if the first language's test were ported. These are the ones to settle first.

- **D1, reviewer default overwrite.** test-dw_io-save-overwrite-confirm.R:32 pins that a reviewer re-saving an existing sandbox file without `overwrite` succeeds (R resolves `overwrite = NULL` to TRUE in reviewer mode, dw_io.R:1075). Python's dw_save defaults to `overwrite=False` in every mode (dw_io.py:839) and would raise `FileExistsError`. Stata always replaces.
- **D2, producer overwrite confirmation.** test-dw_io-save-overwrite-confirm.R:5 pins that a non-interactive producer overwrite without `force = TRUE` stops (dw_io.R:1160). Python has no `force`, so `overwrite=True` replaces a producer deposit without confirmation. Stata replaces with no gate at all.
- **D3, `.gz` mirror suffix.** test-dw_io-compress-mirror.R:18, :48, :68 pin the #25 fix. In Python's dw_save, `_dw_remote_mirrors(path)` (~dw_io.py:1003) runs before `path = path + ".gz"` (~:1046), so the Teams and Z: mirrors get the bare name, and the overwrite gate checks the bare name. Confirmed by running it: a compressed producer save leaves `canonical/…/out.csv` holding gzip bytes.
- **D4, remote mirrors for a canonical primary.** test-dw_io-canonical-self-mirror.R:15 pins `.dw_remote_mirrors()$teams` as NA. Python's `_dw_remote_mirrors` returns `teams = primary` (dw_io.py ~475, docstring too). The R source comment claims it "matches Python". dw_save behaves the same in both, because Python's `_dw_mirror_to_teams` skips a self-copy, but the helper contracts disagree.
- **D5, dw_compare degenerate inputs.** test-dw_io-compare-degenerate.R:4-56 pins warnings and first-deposit handling. Python has none: an empty side runs silently, and a missing reference raises from dw_use. Stata stops with error 601 on a missing file.
- **D6, reviewer guard roots in Stata.** test-dw_io-save-roundtrip.R:41 pins a refusal under a `teamsFolderCanonical`-only root. Stata's guard (dw_save.ado:87) does not check that global, so the same configuration would write. Stata also uses a bare prefix with no slash normalisation, where R and Python check path boundaries (test-dw_io-canonical.R:23 / test_dw_is_canonical.py:44).
- **D7, false cross-reference.** test_dw_project.py:448 (`test_178_eol_variants_match_r`) says "same bytes as the R test", but test-dw_project.R has no EOL-variant hash test (only :272, the binary-format case).
- **D8, user fallback.** test-dw_project.R:286-288 pins the OS user when USERNAME, LOGNAME, USER and LNAME are all unset. The Stata helper's `current_user()` returns `""` in that case (dw_stata_helpers.py:47-53). Python's `_current_user` uses `getpass.getuser()`, which matches R.

---

## 4. Weak tests

1. **test-dw_io-gzip.R:30 ("plain .csv stays uncompressed")** would pass with compression wrongly on. `readLines()` opens files in text mode, and R's `file()` decompresses gzip transparently in text mode. Checked here: `readLines()` on a gzip file returned `"a,b"`, which matches `^[A-Za-z"]`. Fix: read the first two bytes with `file(p, "rb")` and assert they are not `1f 8b`. (test-dw_save-line-endings.R:46 already checks the exact bytes and is the real pin.)
2. **test-dw_io-canonical-self-mirror.R:34** asserts only that no "Teams mirror FAILED" warning appears. Before the fix, that warning appeared only on Windows (file.copy onto itself), so on Linux and macOS this test passes with the bug present. The helper test at :15 is the real pin. The test also does not pin `dw_z_available` / `dwZDrive`, unlike test-dw_io-compress-mirror.R.
3. **test-standalone-pipe-binding.R:15 and :35** evaluate a hand-copied guard expression, not the guard in `aggregate_data_v2.R`. They pass if the guard in the source is removed or changed. Fix: parse `aggregate_data_v2.R`, extract the top-level `if (!exists("%>%" ...))` call, and evaluate that. Only :4 tests the package.
4. **test-dw_aliases.R and test-dw_aliases-v045.R** use `exists(..., mode = "function")` from inside the testthat environment, which sees the package's internal objects. They pass even if an `export()` line is dropped from NAMESPACE, which is the failure they exist to catch (Python checks `__all__`). Fix: check `getNamespaceExports("csotoolkit")`.
5. **test-dw_git_timeout.R:57 (G3)** is skipped on Windows, and it is R's only test that a timeout counts as "not settled". On Windows, where the toolkit mostly runs, nothing checks fail-closed. Python's G3 is skipped too, but Python's G1b mock covers it on every OS.
6. **test-dw_io-save-overwrite-confirm.R:5 and test-dw_io-mode-contract.R:141** prove a refusal by the error message only. They do not check that the existing deposit kept its bytes, so a regression that wrote and then errored would pass.
7. **test-dw_io-mode-contract.R:141** is titled "refuses when ANY destination already exists", but only the primary exists before the second write. A mirror-only collision is exercised only in the `.gz` case (test-dw_io-compress-mirror.R:68).
8. **test-dw_io-save-roundtrip.R:28** checks the dw_isid envelope but not that no file and no sidecar were written. The parity case save_isid_duplicate does check that.
9. **test-dw_io-mode-contract.R:20** pins the literal `"0.13.0"`. It fails on every version bump and does not check the value against DESCRIPTION (the parity case toolkit_version_stamp does). Brittle rather than blind.
10. **Broad patterns.** test-dw_io-compare-degenerate.R:56 accepts any error, so an unrelated crash would pass. test-dw_io-dialect.R:77 matches `"should be one of|fwrite|base|unknown"`, which almost any message passes. test-dw_io-compare-degenerate.R:30 accepts `"first deposit|not found|empty"`.
11. **test_collab_guards.do sections 4 (:115-119) and 6 (:141-154)** assert only that dw_save did not stop. The note is not checked in section 4, and in section 6 nothing confirms the guards were skipped rather than not triggered: lineage is not read back. Sections 2, 3, 5 and 7 check rc 459 only, never the message. The `.do` suites run only through the local `sh tools/certify`, not CI (stated at collab:11), so they can rot unnoticed.
12. **Hermeticity.** test_dw_aliases_and_root.py:44 calls `_state.configure(teamsWrkData="/tmp/wrk", ...)` without a monkeypatch, so the values leak into every later test, and test outcomes depend on order. test-dw_io-canonical.R:1, test-dw_io-paths.R:31 and test-dw_io-frozen-root.R:20 call `local_state()` with no arguments, which snapshots but does not clear the globals. On a session with a profile loaded they would fail; they would not pass falsely.
13. **test-dw_save-line-endings.R:36 (L2)** reads with `gzfile()`, which also reads plain files. It proves LF only, not that the file is gzipped. That is correct for its stated claim, and gzip magic is covered by test-dw_io-gzip.R:6.
14. **test_unc_mirror_paths.py** replaces `_normalize` with a pure string function on purpose, so the real Windows mapped-drive-to-UNC resolution is never exercised. Acceptable, and documented, but the end-to-end path is untested.
