# QA audit: unit tests for projects, stages, deposits, collaboration and config

Code as of `develop` at 8eb2400 (after #285) (read-only audit, 2026-12-05). Nothing was run; every claim below comes from reading the test and source files in full.

## How to read the tables

Cell values:
- `file:line` is the test (the line where the `test_that`/`def test_`/numbered Stata step starts, or the assertion line where that is more precise).
- `—` means the language does not have the function (from `book/_generated/parity-functions.md`) or the behaviour cannot apply (stated in the cell).
- `MISSING` means the language has the function but no unit test checks the behaviour.

Short names used in cells:

| short | file |
|---|---|
| `dp.R` | r/tests/testthat/test-dw_project.R |
| `st.R` | r/tests/testthat/test-dw_stage.R |
| `dep.R` | r/tests/testthat/test-dw_deposit.R |
| `ub.R` | r/tests/testthat/test-create-profile-user-block.R |
| `zp.R` | r/tests/testthat/test-create-profile-z-probe.R |
| `pss.R` | r/tests/testthat/test-profile-sector-script.R |
| `cssdw.R` | r/tests/testthat/test-create-sector-script-dw-paths.R |
| `cp.R` | r/tests/testthat/test-create_project.R |
| `cr.R` | r/tests/testthat/test-check-records.R |
| `gi.R` | r/tests/testthat/test-gitignore-templates.R |
| `gt.R` | r/tests/testthat/test-dw_git_timeout.R |
| `dp.py` | python/tests/test_dw_project.py |
| `st.py` | python/tests/test_dw_stage.py |
| `dep.py` | python/tests/test_dw_deposit.py |
| `ub.py` | python/tests/test_profile_user_block.py |
| `zp.py` | python/tests/test_profile_z_probe.py |
| `pss.py` | python/tests/test_profile_sector_script.py |
| `cssdw.py` | python/tests/test_create_sector_script_dw_paths.py |
| `cp.py` | python/tests/test_create_project.py |
| `gt.py` | python/tests/test_git_timeout.py |
| `cg.do` | stata/tests/test_collab_guards.do |
| `cub.do` | stata/tests/test_config_user_block.do |
| `ig.do` | stata/tests/test_indent_guard.do |
| `sh.py` | stata/tests/test_dw_stata_helpers.py (pytest of stata/src/dw_stata_helpers.py, the Python behind Stata's dw_save guards) |

Other files that touch these functions: the alias tests (`test-dw_aliases.R`, `test-dw_aliases-v045.R`, `test_dw_aliases_and_root.py`) only check that `dw_create_profile`, `dw_review_profile` and `dw_create_sector_script` are aliases. `python/tests/manual/error_envelope_test.py` exercises some refusals (create_profile / create_sector_script exists, review_profile missing file, dw_set_collaboration in reviewer mode), but `conftest.py` sets `collect_ignore = ["manual"]`, so pytest never runs it; it is not counted as coverage.

Which languages have which function (from parity-functions.md): Stata has only `dw_collaboration` and `dw_load_config` in this scope (plus the guards inside its `dw_save`). R and Python have everything else except `dw_load_config` (Stata only). `tools/check.R`, the pre-push hook and the `.gitignore` templates are shared template files, not per-language functions.

---

## 1. Per-function tables

### 1.1 `dw_collaboration` (R, Python, Stata)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| No cso_project.yml means single-producer | dp.R:31 | dp.py:71 | cg.do:63-68 | collab_project_file (`before`) |
| Records "no project file" (NA / None / empty) | dp.R:37 | dp.py:74 | MISSING | — |
| Sets the session start, ISO-8601 UTC `+0000` | dp.R:38 | dp.py:75 | MISSING (cg.do:74-75 checks the sidecar's written_at, not $dw_session_start) | — |
| Finds the file by walking up from a subfolder | dp.R:42 | dp.py:78 | MISSING (every step cds into the folder holding the file) | collab_project_file (R, Py only) |
| Caches the model; a later edit is not seen until `refresh`/`root` | dp.R:50-54 | dp.py:84-87 | MISSING | — |
| The walk stops at the repository root (parent folder's file ignored) | dp.R:57 | dp.py:90 | MISSING | collab_project_file `stops_at_git` (R, Py only) |
| A `.git` *file* (worktree) also stops the walk | MISSING | MISSING | MISSING (source handles it: dw_collaboration.ado:55) | — |
| Unknown `collaboration:` value stops with the envelope | dp.R:65-71 | dp.py:97-102 | cg.do:156-161 (rc 459 only) | collab_project_file `bad_file` (R, Py) |
| Unknown `schema:` stops, message names the schema | dp.R:72-76 | dp.py:103-106 (no envelope/`Fix:` check) | MISSING | — |
| Unparseable YAML stops with the envelope (R/Py doc promise) | MISSING | MISSING | — (hand parser, no YAML errors) | — (`bad_file` is an unknown value, not bad YAML) |
| Default start folder is the profile's `rootFolder`, else the working directory | MISSING | MISSING | MISSING (cwd default is used implicitly in cg.do but `rootFolder` n/a) | — |
| A file written by the project scaffolder is accepted | cp.R:298-299 | cp.py:175 | — | project_scaffold (indirect) |

### 1.2 `dw_set_collaboration` (R, Python; Stata —)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Writes cso_project.yml: schema, model, members | dp.R:364-367 | dp.py:240-243 | — | collab_project_file `project_file` |
| Rendered file text identical across languages | MISSING (only via parity) | dp.py:289 | — | collab_project_file |
| File has LF line endings on every platform | MISSING | MISSING | — | collab_project_file `project_file_cr_bytes` |
| Return value: changed / found / updated counts | dp.R:351-353 | dp.py:231-232 | — | collab_project_file `first` |
| Baseline added without touching any other sidecar field (sha256 kept) | dp.R:357-358 | dp.py:235-236 | — | collab_project_file `sidecar_sha256` |
| Baseline object fields (collaboration, by) | dp.R:359-360 | dp.py:237-238 | — | collab_project_file `baseline_*` (also `at` format) |
| Baseline inserted as text: original bytes up to the closing brace kept | dp.R:362 | dp.py:239 | — | — |
| Session model follows the new setting | dp.R:368 | dp.py:244 | — | collab_project_file `after` |
| Idempotent: second call changes no bytes | dp.R:371-384 | dp.py:247-257 | — | collab_project_file `second` |
| `members = NULL` keeps the existing list | dp.R:385-387 | dp.py:258-259 | — | — |
| Changing members rewrites the file; `collaboration_since` kept when the model is unchanged | MISSING | MISSING | — | — |
| Extra keys already in cso_project.yml survive a rewrite | MISSING | MISSING | — | — |
| A later run skips sidecars written under multi-producer | dp.R:405-407 | dp.py:275-276 | — | — |
| `baseline = FALSE` writes no baseline | MISSING | MISSING | — | collab_project_file `outer_sidecars_updated` |
| Sidecars under `.git/` are skipped | MISSING | MISSING | — | — |
| A CRLF sidecar keeps CRLF when baselined | MISSING | MISSING | — | — |
| Rename failure warns and continues (no partial sidecar) | MISSING | MISSING | — | — |
| Refuses in reviewer mode, writes nothing | dp.R:410-415 | dp.py:279-283 | — | collab_project_file `reviewer_*` |
| Unknown model refused with the envelope | dp.R:416-418 | dp.py:284-286 | — | collab_project_file `bad_model_*` |
| `root` that does not exist refused with the envelope | MISSING | MISSING | — | collab_project_file `no_root_*` |

### 1.3 Multi-producer guards in `dw_save` and the dw_project helpers (R, Python, Stata)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Single-producer sidecars keep today's key set | dp.R:81-88 (exact list) | dp.py:111-116 (exact list) | cg.do:73 (only "no `collaboration` key") | — |
| Write over another producer's output (before session start) only notes it | dp.R:93-101 | dp.py:121-128 | MISSING at dw_save level (cg.do:115-119 asserts nothing); helper: sh.py:83-84 | — |
| Lineage keys present, in order, after the base keys | dp.R:103 | dp.py:130 | cg.do:97 (presence of two keys only) | — |
| previous_sha256 / previous_user / previous_written_at values | dp.R:105-107 | dp.py:132-134 | MISSING (helper sh.py:75 checks previous_sha256 only) | — |
| git_branch and git_commit null outside a repository | dp.R:109 (branch only) | dp.py:135 | MISSING (helper sh.py:101 checks commit inside a repo) | — |
| No `takeover` key on a normal write | dp.R:110 | dp.py:136 | MISSING | — |
| First write: previous_* null | dp.R:113-122 | dp.py:139-145 (previous_written_at not checked) | MISSING (helper sh.py:61-64) | — |
| Out-of-band change stops with the envelope, names `takeover` | dp.R:125-137 | dp.py:148-158 | cg.do:89-90 (rc 459 only, no message check) | collab_out_of_band (R, Py, Stata) |
| Out-of-band refusal leaves the file untouched | dp.R:139 | dp.py:159 | cg.do:91-92 | — |
| Guards also apply in producer mode | dp.R:142-156 | dp.py:162-170 | MISSING (all steps run with `$dw_mode` empty) | — |
| Concurrent write by another user (after session start) stops | dp.R:158-168 | dp.py:173-180 | cg.do:108-110 | — |
| Same user re-writing in the session is not concurrent | dp.R:171-177 | dp.py:183-187 | MISSING at dw_save level; helper sh.py:85 | — |
| A write that arrived through git (committed, unmodified) is not concurrent | dp.R:197-205 | dp.py:381-389 | cg.do:121-134 | — |
| Untracked write is still concurrent | dp.R:213-217 | dp.py:396-398 | MISSING (Stata's untracked case is never tried) | — |
| Committed then rewritten (modified) is still concurrent | dp.R:218-225 | dp.py:399-403 | cg.do:135-139; helper sh.py:102-103 | — |
| A line-ending-only difference is not out-of-band (note printed, write proceeds) | dp.R:228-242 | dp.py:406-417 | — (Stata writes .dta only) | save_line_endings is a different case |
| LF checkout of a CRLF output passes the pre-flight | dp.R:245-257 | dp.py:420-429 | — | — |
| A real change in a CRLF checkout is still out-of-band | dp.R:259-270 | dp.py:432-439 | — | — |
| Binary formats get no line-ending leniency | dp.R:272-277 | dp.py:442-445 | — | — |
| EOL variants are exactly the LF and CRLF hashes | MISSING | dp.py:448-454 | — | — |
| Current user: USERNAME, then LOGNAME, then USER | dp.R:279-285 | dp.py:457-465 | sh.py:106-110 (empty USERNAME -> LOGNAME only) | — |
| Current user: system user when no variable is set | dp.R:286-288 | MISSING | MISSING | — |
| No USERNAME (mac/Linux): sidecar records the user, concurrent guard fires | dp.R:291-302 | dp.py:468-478 | MISSING | — |
| `takeover = TRUE` overrides and the message names what was overridden | dp.R:304-313 | dp.py:190-199 | MISSING (message) | collab_out_of_band `takeover_written` |
| Takeover recorded: user, at (UTC), overrode list | dp.R:315-317 | dp.py:201-203 | cg.do:94-96, 111-113 (overrode only) | — |
| Takeover lineage records the bytes actually replaced | dp.R:318-320 | dp.py:204-205 | MISSING (helper sh.py:75) | — |
| Reviewer sandbox writes skip the guards | dp.R:323-330 | dp.py:208-214 | cg.do:141-153; helper sh.py:76 | — |
| Reviewer writes still record lineage | dp.R:331-332 | dp.py:215 | MISSING | — |
| First write after a baseline is silent and starts the chain | dp.R:390-404 | dp.py:262-274 | helper sh.py:86-87 (note empty) | — |
| An unparseable `written_at` (e.g. Stata's old local format) does not fire concurrent | MISSING | MISSING | MISSING (sh.py:36 only checks parse_iso returns None) | — |
| git timeout: 60 s default, CSO_GIT_TIMEOUT rules | gt.R:40-55 | gt.py:24-36 | sh.py:116-128 | — |
| git calls pass the timeout | gt.R:28-38 (AST check) | gt.py:39-51 | sh.py:131-143 | — |
| A git timeout counts as "not settled" (fail closed) | gt.R:57-72 (skipped on Windows) | gt.py:54-61 (mock, runs everywhere); gt.py:64 (skipped on Windows) | sh.py:145-150 | — |
| API refresh over another user's cache keeps the previous fetch | dp.R:423-448 | dp.py:301-330 | — | — |

### 1.4 `dw_stage` (R, Python; Stata —)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| T1 first stage: copy, hash-verify, sidecar written, sidecar sha = source | st.R:54-67 | st.py:61-68 | — | stage_lifecycle |
| Sidecar has exactly the 8 contract keys | MISSING | st.py:70-71 | — | stage_lifecycle `sidecar_keys` |
| Z: preferred as source when it holds the file | MISSING (st.R:68 accepts "z" or "teams") | st.py:69 | — | stage_lifecycle `source_root` |
| Teams used when Z: lacks the file | MISSING | st.py:144-148 | — | — |
| T2 second run skips the copy (mtime kept) | st.R:71-79 | st.py:74-79 | — | stage_lifecycle `second_call_copied` |
| A re-copy changes the mtime (guards T2/T8) | MISSING | st.py:201-208 | — | — |
| T3 tampered sandbox stops (SANDBOX DRIFT) | st.R:81-86 | st.py:82-86 | — | stage_lifecycle `drift_stops` |
| T4 `overwrite = TRUE` restores from source | st.R:88-97 | st.py:89-94 | — | stage_lifecycle `overwrite_restores` |
| T4 no temp file left after overwrite | MISSING | st.py:95 | — | — |
| T5 upstream change warns and does not re-copy | st.R:99-112 | st.py:98-108 | — | stage_lifecycle `upstream_*` |
| T6 Z:/Teams disagree stops before any copy; no sidecar, no temp | st.R:114-121 | st.py:111-116 | — | stage_lifecycle `mirrors_disagree_stops` |
| No-op outside reviewer mode, returns the input, creates nothing | st.R:123-133 | st.py:119-123 | — | — |
| T7 canonical-rooted input mapped to the sandbox; sidecar sandbox-side | st.R:135-155 | st.py:126-132 | — | stage_lifecycle `returns_sandbox` (partly) |
| T8 canonical input idempotent on second call | st.R:157-166 | st.py:135-141 | — | — |
| Missing in sandbox, Z: and Teams stops (not found) | MISSING | st.py:151-155 | — | — |
| Sandbox copy without a sidecar stops | MISSING | st.py:158-161 | — | — |
| Sidecar of another type (e.g. dw_save) refused | MISSING | st.py:164-170 | — | — |
| Copy failure retried once, then stops (COPY INTEGRITY) and cleans up | MISSING | st.py:211-226 | — | — |
| Sidecar mtime format (local, `+HHMM`), staged_at ends `Z` | MISSING | st.py:173-180 | — | stage_lifecycle `mtime_format_ok` |
| Unchanged source not re-hashed (size + mtime fast path) | MISSING | st.py:183-198 | — | — |
| A sidecar written by the other language verifies without warning | MISSING (R reading a Python sidecar) | st.py:229-260 (Python reading R's layout) | — | stage_lifecycle (notes) |
| Errors carry the envelope | MISSING (regexp on the tag only) | MISSING (match on the tag only) | — | stage_lifecycle `envelope` |
| `dw_use(stage = TRUE)` reads the staged copy | MISSING | st.py:263-266 | — | — |
| `dw_use` follows `dw_autostage` | MISSING | st.py:269-272 | — | — |
| `stage = FALSE` overrides `dw_autostage` | MISSING | st.py:275-278 | — | — |
| `dw_use` does not stage by default | MISSING | st.py:281-284 | — | — |

### 1.5 `dw_fetch_inputs` / `dw_check_deposit` (R, Python; Stata —)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| D1 empty local folder filled from Teams; sha256 = source; teams = match; no temp file | dep.R:52-65 | dep.py:57-66 | — | deposit_fetch_inputs |
| D2 Z: preferred as copy source; z and teams both match | dep.R:67-73 | dep.py:69-75 | — | — |
| D3 `copy = FALSE` reads in place, local untouched, folder layout mirrored (.gitkeep) | dep.R:75-86 | dep.py:78-86 | — | — |
| D4 partial local set completed; matching local file kept as "local" | dep.R:88-95 | dep.py:89-96 | — | — |
| D5 local file differs from deposit stops with the envelope | dep.R:97-105 | dep.py:99-104 | — | — |
| D6 local file missing from deposit stops with the envelope | dep.R:107-115 | dep.py:107-113 | — | — |
| D7 Teams and Z: disagree stops, nothing copied | dep.R:117-126 | dep.py:116-122 | — | — |
| D8 no input anywhere stops | dep.R:128-134 | dep.py:125-128 | — | — |
| README.md (non-input) never counted as an input | MISSING (D8 title claims it; see Weak tests) | MISSING | — | deposit_fetch_inputs (pattern excludes it) |
| D9 local inputs with no reachable deposit cannot be verified | dep.R:136-143 | dep.py:131-137 | — | — |
| D10 `stop_on_fail = FALSE` returns the report (ok, teams, z) | dep.R:145-155 | dep.py:140-149 | — | — |
| D11 explicit `teams_root` overrides the session globals | dep.R:157-164 | dep.py:152-159 | — | — |
| Explicit `z_root` overrides the session globals | MISSING | MISSING | — | — |
| D12 a path outside local_root rejected | dep.R:193-199 | dep.py:162-167 | — | — |
| D13 `gitkeep` keeps every local and deposit folder visible; idempotent | dep.R:166-180 | dep.py:170-180 | — | — |
| D14 `gitkeep = FALSE` creates none; `pattern = NULL` ignores .gitkeep | dep.R:182-191 | dep.py:183-190 | — | — |
| Copy failure retried, then stops with the envelope, no partial file | MISSING | MISSING | — | — |
| A local file that differs only from Z: (Teams matches) is reported | MISSING | MISSING | — | — |
| Manifest round-trips through dw_save metadata | MISSING | dep.py:193-204 | — | — |

### 1.6 User-config resolution: `create_profile`'s generated profile (R, Python) and `dw_load_config` (Stata)

| behaviour | R (profile) | Python (profile) | Stata (`dw_load_config`) | parity case |
|---|---|---|---|---|
| dw_mode from the user's block; another user's block ignored | ub.R:38-43 | ub.py:41-44 | cub.do:37-47 | config_user_block (`user_block`) |
| dw_mode_by_project for this project beats dw_mode | ub.R:46-52 | ub.py:47-51 | cub.do:54-61 | config_user_block (`project_override`) |
| Another project's override is not adopted | MISSING | MISSING | cub.do:62-64 | config_user_block (`other_project`) |
| Flat (top-level only) layout still works | ub.R:55-60 | ub.py:54-57 | cub.do:66-71 | config_user_block (`flat`) |
| Top-level dw_mode_by_project applies when the block has none | MISSING | MISSING | cub.do:73-78 | config_user_block (`top_level_map`) |
| No dw_mode for this user stops; nothing set | ub.R:63-71 | ub.py:60-69 | cub.do:80-85 | config_user_block (`missing`) |
| The stop prints the YAML to add, user and project filled in | ub.R:68-70 | ub.py:63-65 | MISSING | — |
| An invalid dw_mode value (e.g. "author") stops | MISSING | MISSING | cub.do:87-90 | — |
| dw_mode_by_project given a single value stops | ub.R:73-75 | MISSING | cub.do:92-95 | — |
| Path keys: the user block beats the top level | MISSING | MISSING | cub.do:49 | — |
| Path keys: a top-level key fills a gap | MISSING (cp.R:270-282 uses block keys only) | MISSING | cub.do:50 | — |
| Another tool's block (e.g. `datalib:`) never leaks, even a colliding key | MISSING | MISSING | cub.do:51; ig.do:18-43 | config_user_block (`missing` has a datalib block, dw_mode only) |
| Reports user, project and the dw_mode source | — | — | cub.do:47, 52, 61, 71 | — |
| Default project = the repository folder's name | — (repo_name is baked in) | — | cub.do:97-101 (only "non-empty"; weak) | — |
| User falls back USERNAME -> USER (-> c(username) in Stata) | MISSING (tests set both to the same value) | MISSING | MISSING | — |
| Config file missing stops (R/Py profile; Stata rc 601) | MISSING | MISSING | MISSING | — |
| dw_apis_allowed follows the mode | ub.R:43, 52 | MISSING | — | — |
| A Claude Code session as producer gets a notice; a person / reviewer does not | ub.R:114-126 | ub.py:87-98 | — | — |

### 1.7 `create_profile` (R, Python; Stata —), other behaviours

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Emits the collaboration-model block | dp.R:452-459 | dp.py:335-340 (no "Collaboration model" text check) | — | review_profile_checks (generated) |
| `overwrite = FALSE` refuses an existing profile, file unchanged | MISSING | MISSING (only the uncollected manual script) | — | — |
| `overwrite = TRUE` replaces | MISSING | MISSING | — | — |
| `include_dw_mode = FALSE` omits the mode block | MISSING | MISSING | — | — |
| Z1 Z: block uses the timeout-bounded probe, profile parses | zp.R:23-29 | zp.py:35-40 | — | — |
| Z2 no Z: block without the flag | zp.R:31-34 | zp.py:43-46 | — | — |
| Z3 generated probe reports existing and missing paths | zp.R:36-40 | zp.py:49-52 | — | — |
| Z4 a drive-letter probe answers within the timeout (Windows) | zp.R:42-50 | zp.py:55-61 | — | — |
| Never installs packages; a missing package stops with the list | ub.R:78-91 | — (Python profile has no packages block) | — | — |
| Keeps a `rootFolder` set before sourcing; projectFolder = rootFolder | pss.R:32-38 (text) | pss.py:40-44 (text) | — | — |
| A scaffolded sector script runs against the profile | pss.R:6-30 | pss.py:21-37 | — | — |
| ... and projectFolder resolves to the repository | pss.R:28 | MISSING | — | — |
| Sentinel name converts `-` and `.` to `_` | MISSING (only for the scaffolder's template: cp.R:229-233) | MISSING (cp.py:162-164, same) | — | — |
| Creates `output_path` when missing | MISSING | MISSING | — | — |

### 1.8 `review_profile` (R, Python; Stata —)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| A generated profile has no "fail" | ub.R:98; cp.R:218 | MISSING | — | review_profile_checks `generated` |
| "User block" check passes the generated profile, warns on top-level-only | ub.R:93-111 | ub.py:72-84 | — | review_profile_checks |
| "Collaboration model block": pass with block, pass without file, warn for multi-producer without block | dp.R:452-476 | dp.py:335-356 | — | review_profile_checks |
| An unreadable cso_project.yml gives "warn" | MISSING | MISSING | — | — |
| `require_dw_mode = FALSE` turns the mode/guard fails into warns | MISSING | MISSING | — | review_profile_checks `bare_lax` |
| `require_z_drive_check = TRUE`: pass with the block | cp.R:223-224 | MISSING | — | — |
| `require_z_drive_check = TRUE`: fail without it | MISSING | MISSING | — | — |
| Bare profile verdicts (all ten checks) | MISSING | MISSING | — | review_profile_checks `bare` |
| Missing file refused with the envelope | MISSING | MISSING (only the uncollected manual script) | — | review_profile_checks `missing_*` |
| Non-UTF-8 profile refused (Python only) | — | MISSING | — | — |

### 1.9 `create_sector_script` / `create_dw_sector_script` (R, Python; Stata —)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| DW wrapper uses 011_rawdata / 013_wrkdata; no 011_input / 013_output | cssdw.R:8-30 | cssdw.py:21-27 | — | sector_scripts `dw` |
| DW wrapper writes to 01_dw_prep/012_codes/<code>/00_run_<code> | MISSING | cssdw.py:23 | — | sector_scripts `dw.path` |
| Generic defaults are the deposit stages | MISSING | cssdw.py:30-34 | — | sector_scripts `generic` |
| Explicit input/output subpaths win | MISSING | cssdw.py:37-41 | — | sector_scripts `custom` |
| Input and output are not swapped | MISSING | MISSING | — | sector_scripts (`input`, `output`) |
| DW sentinel references projectFolder, not profile_DW_Production | cssdw.R:32-56 | — (Python checks `profile_<name>` by design; see sector_scripts notes) | — | — |
| Exists + `overwrite = FALSE` refused with the envelope | MISSING | MISSING (manual script only) | — | sector_scripts `exists_*` |
| `overwrite = TRUE` replaces a hand edit | MISSING | MISSING | — | sector_scripts `overwritten` |
| Generated script refuses to run when the profile is not loaded | MISSING | MISSING | — | — |
| Generated script runs against a create_profile() profile | pss.R:6-30 | pss.py:21-37 | — | — |
| Generated code parses | MISSING (unit) | MISSING (unit) | — | sector_scripts `parses` |

### 1.10 `create_research_project` / `create_official_stats_project` (R, Python; Stata —)

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| Research project gets exactly the documented files | cp.R:70-78 | cp.py:93-98 | — | project_scaffold |
| Official-statistics project gets exactly the documented files | cp.R:80-85 | cp.py:101-105 | — | project_scaffold |
| .gitignore, hook, .gitattributes are the template bytes; hook has no CR | cp.R:87-101, 107 | cp.py:108-121 | — | project_scaffold |
| .gitattributes keeps hooks/helpers LF and outputs `-text` (line check) | cp.R:97-100 | MISSING (bytes only) | — | — |
| testthat helper is the template bytes | cp.R:102-103 | MISSING | — | project_scaffold |
| tools/check.R per-kind settings (OUTPUT_DIRS, DATA_DIRS, AUDIT_MODE, CHECKS) | cp.R:111-129 | cp.py:124-139 | — | project_scaffold |
| AUDIT_PATHS for research = "R" | cp.R:122 | MISSING | — | project_scaffold |
| tests/testthat.R SOURCE_DIRS per kind | cp.R:130-131 | MISSING | — | project_scaffold |
| No unfilled {{placeholder}} | cp.R:133-136 | cp.py:140-144 | — | — |
| test-project.R points at the kind's input manifest | cp.R:137-138 | MISSING | — | project_scaffold |
| AUDIT_MODE at run time: warn (research) / fail (official); env override; bad value | cp.R:141-173 | MISSING (R script; Python writes the same bytes) | — | — |
| Official stats: deposit stages ignored, their sidecars/READMEs kept; every written file committable | cp.R:175-202 | MISSING (same template bytes) | — | — |
| profile_<project>.R written: sentinel, repo_name, parses, no install.packages | cp.R:204-216 | cp.py:147-158 (no parse / install check) | — | project_scaffold |
| review_profile passes the generated profile (no fail; user block + collab pass) | cp.R:217-224 | — (R profile; noted in cp.py:156-157) | — | — |
| Official stats add teamsWrkData; research does not | cp.R:225-228 | cp.py:159-161 | — | — |
| A folder name that is not a valid R name still gives a valid sentinel | cp.R:229-233 | cp.py:162-164 | — | — |
| Generated profiles load against a user-block config (mode, by_project, missing) | cp.R:236-261 | MISSING (R profile) | — | — |
| Official profile: reviewer sandbox paths, producer Teams paths, Z: advisory | cp.R:263-282 | MISSING | — | — |
| Official profile: reviewer without sandboxRoot refused | cp.R:283-285 | MISSING | — | — |
| cso_project.yml: schema, model, today's date, members | cp.R:288-296 | cp.py:167-174 | — | project_scaffold |
| cso_project.yml: single-producer has no members | cp.R:301-305 | MISSING | — | — |
| `collaboration` required, no default; unknown refused; nothing created | cp.R:308-316 | cp.py:178-186 | — | project_scaffold_guards `no_model`, `bad_model` |
| Members must be plain YAML handles | cp.R:314-315 | cp.py:184-185 | — | — |
| Second identical run: all "unchanged" | cp.R:323-324 | cp.py:192-193 | — | project_scaffold_guards `second_all_unchanged` |
| A differing file refused, "Nothing was written", file kept | cp.R:326-330 | cp.py:194-197 (no "Nothing was written") | — | project_scaffold_guards `conflict_*` |
| `overwrite = TRUE`: only the differing file overwritten, others unchanged | cp.R:332-336 | cp.py:198-201 | — | project_scaffold_guards `overwrite_*` |
| `overwrite = TRUE` leaves the user's own (non-template) files alone | cp.R:327, 337 | MISSING | — | — |
| A conflict anywhere stops before any write | cp.R:340-347 | cp.py:204-210 | — | project_scaffold_guards `conflict_stopped_before_writing` |
| `path` is a file, or a needed file path is a folder: refused before writing | MISSING | MISSING | — | — |
| workflows = TRUE: opt-in workflows byte for byte, dispatch + PR to main | cp.R:349-369 | cp.py:213-227 | — | project_scaffold |
| vendor = TRUE: helpers of the latest tag, manifest fields | cp.R:371-390 | cp.py:234-248 (no `source` check) | — | project_scaffold |
| Vendoring reads the tag, not the branch or working tree | cp.R:392-409 | cp.py:251-265 | — | — |
| toolkit_version picks the tag; default = latest release (version order, rc skipped) | cp.R:411-433 | cp.py:268-284 | — | — |
| Missing tag / clone without tags stops before writing | cp.R:435-448 | cp.py:287-297 | — | project_scaffold_guards `vendor_no_tag_*` |
| Default set skips helpers the tag lacks; a listed file must exist | cp.R:450-470 | cp.py:300-315 | — | — |
| A vendor list always includes what tools/check.R needs | cp.R:472-479 | cp.py:318-323 | — | — |
| Vendoring without a git clone stops before writing | cp.R:481-496 | cp.py:326-338 | — | project_scaffold_guards `vendor_not_a_clone_*` |
| git = TRUE: develop branch, hooksPath, executable bits, no commit | cp.R:498-510 | cp.py:341-352 | — | — |
| git = TRUE without git on PATH refused | MISSING | MISSING | — | — |
| Shipped template copies match the repository's templates/ | cp.R:512-538 (skips off-CI) | cp.py:355-366 (also R's inst/ copy) | — | — |
| R and Python write the same files byte for byte | — | cp.py:377-400 (skips without R / pkgload) | — | project_scaffold |
| Agent files: AGENTS.md (embargo only in official), CLAUDE.md, settings.json | cp.R:540-555 | cp.py:403-418 | — | — |
| decisions.md is the template bytes | cp.R:551 | MISSING | — | — |
| Generated profile carries the Claude Code producer notice | cp.R:557-558 | MISSING | — | — |
| Exported from the package | (implicit) | cp.py:88-90 | — | — |

### 1.11 Check records (`tools/check.R --record`, pre-push hook) and `.gitignore` templates

Shared template files; R tests them in a scaffolded repository. Python scaffolds the same bytes (cp.py:355-366 template match; cp.py:377-400 R/Python byte parity, which skips without R), so there is no separate Python implementation to test. Stata has no scaffolder.

| behaviour | R | Python | Stata | parity case |
|---|---|---|---|---|
| `--record` writes a passing record named by the content hash and commits it alone; hash survives the commit | cr.R:32-55 | — (shared file) | — | — |
| A second `--record` finds the record, no new commit | cr.R:56-60 | — | — | — |
| `--record` refuses `--only`, `--skip` and a dirty tree (exit 2), writes no record | cr.R:63-73 | — | — | — |
| A failing check writes no record (exit 1) | cr.R:75-85 | — | — | — |
| pre-push passes a recorded tip, refuses an unrecorded one, rejects a bad MODE | cr.R:87-111 (skips without sh) | — | — | — |
| Neither .gitignore template ignores a check record | cr.R:113-123 | — | — | — |
| The `[shared]` blocks of the two templates are identical, in order | gi.R:65-87 (skips off-CI if not found) | — | — | — |
| Embargo, release-record and raw-data rules only in official-stats; release re-include after the embargo | gi.R:89-112 | — | — | — |

---

## 2. Gaps (every MISSING), ranked by risk

Rank 1 is the riskiest. "(parity: X)" means the parity case covers the behaviour across languages, so the unit gap is less urgent but still a gap.

### High: guards, refusals, data loss

1. **create_profile `overwrite = FALSE` refusal** (R, Python; no parity case; Python only in the uncollected manual script). A hand-edited profile can be overwritten silently if this breaks. Test: create twice; expect the `[cso_toolkit.create_profile]` envelope and the first file's bytes unchanged; then `overwrite = TRUE` replaces.
2. **create_research_project `overwrite = TRUE` keeps the user's own files** (Python; R cp.R:337). Test: add `data/notes.txt`, rerun with overwrite, assert it is still there with its content.
3. **Project generators refuse a `path` that is a file, or a needed path that is a folder, before writing** (R, Python). Test: point `path` at a file; create a folder named `README.md`; assert the envelope and an unchanged tree.
4. **Stata dw_save guards in producer mode** (Stata; all steps run with `$dw_mode` empty). Test: `global dw_mode "producer"` with canonical globals set, change the .dta out of band, assert rc 459.
5. **Stata dw_collaboration stops at the repository root and walks up from a subfolder** (Stata; R/Py and parity collab_project_file cover R/Py only). A wrong model turns the guards off or on. Test: cso_project.yml above a folder holding `.git`, `dw_collaboration, root(<repo>/sub) refresh` returns single-producer; and a file in the repo root is found from `sub/`.
6. **dw_stage refusals in R: missing everywhere, sandbox copy without a sidecar, a sidecar of another type** (R; Python st.py:151-170). Test: port st.py:151-170.
7. **dw_stage copy failure: one retry, then COPY INTEGRITY and full clean-up** (R; Python st.py:211-226). Test: mock `file.copy` to write a partial file and fail; assert the error, two calls, no temp, no sandbox file, no sidecar.
8. **dw_fetch_inputs copy failure: retry, envelope, no partial file** (R, Python). Test: mock the copy to fail twice; assert the `[cso_toolkit.dw_fetch_inputs]` envelope and no `.dw_fetch.tmp` or target file.
9. **Generated sector script refuses to run when the profile is not loaded** (R, Python; not in parity). Test: run the generated script without sourcing the profile; expect a non-zero exit and "Project profile not loaded" / "not initialised".
10. **create_sector_script refuses an existing script; `overwrite = TRUE` replaces it** (R, Python; parity: sector_scripts). Test: generate twice; expect the envelope; edit; overwrite; assert the edit is gone.
11. **Stata dw_collaboration schema mismatch refusal** (Stata). Test: `schema: cso_project/9`, assert rc 459.
12. **dw_set_collaboration refuses a missing `root`** (R, Python unit; parity: collab_project_file). Test: `root = <absent>`; expect the envelope and no file created.
13. **review_profile refuses a missing file** (R, Python unit; parity: review_profile_checks). Test: nonexistent path; expect the envelope.
14. **Config file missing: the profile stops (R, Python) and dw_load_config stops with rc 601 (Stata)**. Test: run the profile with no user_config.yml; expect non-zero and "Configuration file not found"; Stata `capture dw_load_config, filepath(<absent>)`, assert `_rc == 601`.
15. **An invalid dw_mode value stops the R and Python profiles** (R, Python; Stata cub.do:87-90). Test: `tester:\n  dw_mode: "author"`; expect non-zero and "No valid dw_mode".
16. **Python profile: dw_mode_by_project given a single value stops** (Python; R ub.R:73-75, Stata cub.do:92-95). Test: port ub.R:73-75.
17. **Stata takeover records user and time; lineage previous_* values; reviewer writes still record lineage** (Stata). The audit trail of an override. Test: extend `_sidecar` to return takeover.user/at and previous_sha256; assert against the replaced bytes.
18. **Untracked write by another user is concurrent in Stata** (Stata; R dp.R:213-217). Test: in cg.do step 5, before the commit, assert rc 459.
19. **A `.git` file (worktree) stops the dw_collaboration walk** (R, Python, Stata). The toolkit is used from worktrees. Test: write a `.git` file (not folder) in the repo, a cso_project.yml above it, assert single-producer.
20. **Unparseable `written_at` (Stata's old local format) does not fire concurrent** (R, Python, Stata). Test: sidecar by another user with `written_at: "21 Nov 2026 10:00:00"`, session start in the past; assert no stop (or the documented outcome).
21. **R: a git timeout counts as "not settled" is never run on Windows** (R; gt.R:57 skips on Windows). Test: mock `system2` (as gt.py:54-61 does) to return status 124 and assert `.dw_git_settled()` is FALSE.
22. **dw_collaboration on unparseable YAML stops with the envelope** (R, Python). Test: write `collaboration: [unclosed`; expect the envelope.
23. **Path keys: the user block beats the top level, and another tool's block never leaks** (R, Python profiles; Stata cub.do:49-51, ig.do). Test: config with `tester: sandboxRoot: A`, top-level `sandboxRoot: B`, `datalib: sandboxRoot: C`; print the resolved value from the official-stats profile.

### Medium

24. **dw_set_collaboration: changing members rewrites the file and keeps `collaboration_since`; extra keys survive** (R, Python). Test: set with members A, then A+B; assert changed = TRUE, same since date, an added `foo: bar` line kept.
25. **dw_set_collaboration `baseline = FALSE`** (R, Python unit; parity: collab_project_file). Test: assert sidecars_updated = 0 and sidecar bytes unchanged.
26. **dw_set_collaboration skips sidecars under `.git/` and keeps CRLF in a CRLF sidecar** (R, Python). Test: put a sidecar in `.git/x/`, and a CRLF sidecar; assert the first untouched, the second baselined with CRLF.
27. **dw_set_collaboration: rename failure warns and continues** (R, Python). Test: lock or mock rename; assert the warning envelope and no `.tmp` left.
28. **dw_set_collaboration writes LF on every platform** (R, Python unit; parity: collab_project_file). Test: assert no 0x0D byte in cso_project.yml.
29. **R dw_use(stage = TRUE), `dw_autostage`, `stage = FALSE` override, and no staging by default** (R; Python st.py:263-284). Test: port those four tests.
30. **R dw_stage: Z: preferred / Teams fallback** (R; st.R:68 accepts either). Test: assert `source_root == "z"`; delete the Z: copy and assert "teams".
31. **R dw_stage: a re-copy changes the mtime** (R; Python st.py:201-208). Without it, T2/T8 prove nothing. Test: port st.py:201-208.
32. **Stata dw_collaboration caches the model; session start is set** (Stata). Test: edit the file without `refresh`, assert the cached model; assert `r(session_start)` matches ISO-8601 `+0000`.
33. **Stata dw_save: same-user re-write not concurrent; no-USERNAME sidecar user** (Stata; helper-level only). Test: two dw_save calls by the same user after a past session start; and with USERNAME empty, assert the sidecar user from LOGNAME/USER.
34. **dw_collaboration default root is `rootFolder`** (R, Python, Stata n/a for rootFolder; cwd default untested in Stata too). Test: set `rootFolder` to a repo with a multi-producer file, call with no `root` and `refresh = TRUE`.
35. **Profile and dw_load_config user fallback (USERNAME -> USER -> c(username))** (R, Python, Stata). Test: unset USERNAME, set USER=tester, assert the block is read.
36. **review_profile: `require_dw_mode = FALSE`, `require_z_drive_check = TRUE` fail branch, unreadable cso_project.yml warns** (R, Python; parity covers `bare_lax` only). Test: bare profile with each flag; a cso_project.yml with `collaboration: weird` next to a profile without the block.
37. **review_profile: a generated Python profile has no fail** (Python; parity: review_profile_checks). Test: `assert not (rev.status == "fail").any()`.
38. **create_profile `include_dw_mode = FALSE` omits the mode block** (R, Python). Test: assert no `dw_mode_by_project` / `dw_require_no_api` in the file.
39. **Python profile: dw_apis_allowed follows the mode** (Python; R ub.R:43, 52). Test: print `_state.dw_apis_allowed` in the child and assert False/True.
40. **dw_check_deposit `z_root` override and a Z:-only difference** (R, Python). Test: pass `z_root` with globals unset; make the local file match Teams but differ from Z:, assert `z == "differs"` and `ok == FALSE`.
41. **Python: generated R profiles load against a user-block config, and reviewer without sandboxRoot is refused** (Python; R cp.R:236-285). Python writes the same bytes, so only covered when test_r_python_parity runs (it skips without R/pkgload). Test: skip-if-no-R port of cp.R:236-285, or rely on parity being mandatory in CI.
42. **Python: create_research_project single-producer has no members; refusal says "Nothing was written"** (Python). Test: assert `"members" not in p`; add `Nothing was written` to the match.
43. **Project generators: `git = TRUE` without git on PATH refused** (R, Python). Test: empty PATH; expect the envelope and no files.
44. **R/Python sector script: input and output not swapped; R location, generic defaults, explicit subpaths** (parity: sector_scripts). Test: parse the `input_folder <-` / `output_folder =` lines; port cssdw.py:23, :30-41 to R.
45. **R dw_stage: sidecar has exactly the 8 contract keys; mtime format; not re-hashed; no temp after overwrite; reads a Python-written sidecar** (R; Python st.py:70, 95, 173-198, 229-260; parity covers keys and mtime). Test: port those.

### Low: values, wording, completeness

46. **Stata: the follow-on note is printed** (cg.do:115-119 asserts nothing). Test: `log using` around the save and grep "last written by karen".
47. **Stata: the dw_load_config stop prints the YAML to add** (Stata). Test: log and grep `tester:` / `proj-x: "producer"`.
48. **Stata: default project is the repository folder's name** (cub.do:101 only non-empty). Test: cd into a temp folder `proj-y` with `.git`; assert `r(project) == "proj-y"`.
49. **R: EOL variants are exactly the LF and CRLF hashes** (R; Python dp.py:448-454). Test: port.
50. **R: git_commit null outside a repo; Python: previous_written_at null on first write** (one-line additions to dp.R:109 and dp.py:145).
51. **Python/Stata: system-user fallback when no variable is set** (R dp.R:286-288). Test: monkeypatch `getpass.getuser`.
52. **Python dw_collaboration schema error carries the envelope and `Fix:`** (dp.py:105 matches only the schema text). Test: add the prefix match.
53. **create_profile sentinel conversion, output_path creation, header title/author** (R, Python). Test: `create_profile("my-repo.v2", output_path = <new dir>)`; assert `profile_my_repo_v2 <- TRUE` / `= True` and the folder exists.
54. **Python profile: projectFolder resolves to the repository** (Python; R pss.R:28). Test: print projectFolder in the child.
55. **Python create_project: .gitattributes line checks, helper-project.R bytes, AUDIT_PATHS research, SOURCE_DIRS, manifest path in test-project.R, decisions.md bytes, manifest `source`, profile's Claude notice** (Python; all in R). Byte equality with the shared templates covers most of these. Test: port the single assertions.
56. **Python: non-UTF-8 profile refused** (Python only). Test: write cp1252 bytes; expect RuntimeError with the envelope.
57. **Stata: takeover message** (low wording). Test: log and grep "takeover: replacing".

---

## 3. Contradictions

None found. No test in one language asserts a different result from another language's test for the same input. Closest cases, none of them contradictions:

- **dw_stage source root.** R st.R:68 accepts `"z"` or `"teams"`; Python st.py:69 and parity stage_lifecycle require `"z"` for the same fixture (both mirrors hold the file). R is looser, not contrary. If R's preference broke, its unit test would still pass (listed under Weak tests).
- **Takeover `overrode`.** R/Python (dp.R:317, dp.py:203) expect `["out_of_band", "concurrent"]`; Stata (cg.do:96, 113) expects one guard at a time. The inputs differ (Stata never triggers both at once).
- **Current-user order across functions (a source-level difference, not a test contradiction).** dw_save's sidecar user is USERNAME -> LOGNAME -> USER -> LNAME (dp.R:279-285, dp.py:457-465, sh.py:106-110). The generated profiles and Stata's dw_load_config pick the user block by USERNAME -> USER (-> c(username)) (profile_helpers.R:131, profile_helpers.py:136, dw_load_config.ado:99-103). On mac/Linux with LOGNAME different from USER, the profile reads one user's block while sidecars record another name. No test covers this.
- **Error classes differ by design**: R `stop()`, Python `ValueError` / `PermissionError` / `FileNotFoundError` / `FileExistsError` / `LookupError`, Stata rc 459 / 601. Each test checks its own class; the envelope text is the shared contract.

---

## 4. Weak tests

| test | why weak |
|---|---|
| st.R:68 (T1) | `source_root %in% c("z", "teams")` passes if the Z:-first preference is broken. |
| st.R:71-79 (T2), st.R:157-166 (T8) | "mtime unchanged" proves no re-copy only if a re-copy changes the mtime; R has no counterpart of st.py:201-208, so a copy that preserves dates would pass. |
| st.R:81-86, st.py:82-86 and the other dw_stage stops | Match only the tag (SANDBOX DRIFT etc.), not the `[cso_toolkit.dw_stage]` envelope or `Fix:`; a bare message would pass (parity stage_lifecycle `envelope` checks this). |
| cg.do:115-119 (step 4, follow-on write) | Asserts nothing: passes as long as dw_save does not error. The note it describes is never checked. |
| cg.do:141-154 (step 6, reviewer) | Only checks dw_save returns 0; does not check the write happened or lineage was recorded. |
| cg.do:89-90, 108-110, 138-139 | rc 459 only; does not check which guard fired or the envelope text (step 2/3's takeover `overrode` partly compensates). |
| cg.do:73 (step 1) | "no `collaboration` key" is much weaker than R/Python's exact key-set check (dp.R:88, dp.py:116). |
| cub.do:97-101 (step 8) | `r(project) != ""` passes for any folder name, including a wrong one. |
| dep.R:128-134, dep.py:125-128 (D8) | Title says "README.md is not an input", but `PATTERN` already excludes `.md`, so the test cannot detect README being counted. With `pattern = NULL` (D14) the README is deleted first, so the claim is never tested. |
| gt.R:57-72 (G3) | Skipped on Windows, the main development platform; R has no mock version (Python has gt.py:54-61), so on Windows R's fail-closed timeout path never runs. gt.R:28-38 (G1) only inspects the code's AST for a `timeout =` argument. |
| gt.py:64 (G3) | Skipped on Windows (the mock in gt.py:54 covers the logic). |
| zp.R:42-50, zp.py:55-61 (Z4) | Accepts TRUE or FALSE and only checks time; on a machine where `Q:` is simply unmapped it returns at once, so the dead-mapped case it guards against is never exercised. Skipped off Windows. |
| dp.py:183-187 | No assertion: only "does not raise" (as R's `expect_no_error`, dp.R:176); nothing checks the second write landed. |
| dp.R:286-288 | Computes the expected value with the same logic as the implementation (`Sys.info()[["user"]]` unless "unknown"), so it can only fail if `Sys.info()` itself changes. |
| cssdw.R:8-30 | `grepl("011_rawdata")` anywhere in the file: passes if the folders are swapped (input <-> output) or appear only in a comment; does not check the script's location. |
| cssdw.py:25-26 | Substring presence of both tuples: passes if input and output are swapped. (Parity sector_scripts does distinguish them.) |
| pss.py:21-37 | The child runs with `cwd = repo`, so a projectFolder that wrongly defaults to the cwd still passes; projectFolder's value is not printed or checked (R checks `PF=` at pss.R:28). |
| pss.R:32-38, pss.py:40-44 | Text presence only; nothing sets `rootFolder` before sourcing and checks it is kept. |
| cp.R:512-538 | Skips (not fails) off-CI when templates/ is not reachable, e.g. under a local `R CMD check`. |
| gi.R:65-112 | Same: skips off-CI when templates/gitignore/ is not found. |
| cp.py:377-400 | Skips when R or pkgload is missing, and several Python gaps above (items 41, 55) rely on it. |
| cr.R:87-111 | Skips without `sh`. |
| ub.R tests (all) | `skip_if_not_installed("yaml")`; fine in practice, but the whole user-block suite silently disappears without yaml. |
| dp.py:97-106 | The schema half matches only `cso_project/9`, not the envelope prefix or `Fix:` (R checks both via `expect_envelope`). |
