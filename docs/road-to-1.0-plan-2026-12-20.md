# Road to 1.0.0 (#447): review, corrected sequence and handbook changes

This is the working plan for the road to v1.0.0. It reviews issue #447, corrects it, and gives the sequence of releases with the handbook changes each step needs.

**Where it comes from.** The review was written on 20 December 2026 in the DW-Production project, the toolkit's first consumer, and moved here the same day so the plan lives with the code it changes. It was read-only: nothing in cso-toolkit was changed, posted or run to write it.

**How it is kept.** Sections 1 to 6 are the review as written, read at `develop` commit `98f1cee`. They are not rewritten as work lands. Section 7 records what has been done and what has been decided, and is updated with each pull request that carries out a step. One exception: the breaking clean-up was renumbered, from v0.18.0 to v0.19.0 on 22 December and to v0.20.0 on 23 December, and sections 4 and 5 say v0.20.0 wherever the version is still to come. The same day the lead reserved v0.20.0 for the clean-up (section 7), so the number should not move again. The corrections to #447 in section 2 and decision D1 keep the numbers they had when written.

## How to read this document

**What was checked.** Issue #447 as it stands (last edited 14 December), the 20 issues it names or should name, the code, and the Quarto handbook under `book/`. Everything was read at `develop` commit `98f1cee`, the head after pull request #463 merged. There are no open pull requests, and the latest release is v0.16.0.

**How it was checked.** Three independent reviewers read the repository one commit group earlier (`16e1a8a`). I then re-read each finding below on `98f1cee`. Findings that #463 had already fixed were dropped; they are listed in section 6 so nobody re-opens them.

**Line numbers.** A plain number (`:165`) was re-read on `98f1cee`. A number with `≈` comes from a reviewer's reading at `16e1a8a` and may have moved by a few lines.

**File names.** Chapters are in `book/chapters/`, appendices in `book/appendices/`. Short names used below:

| Short name | File |
|---|---|
| ch. Versioning | `44-versioning-release.qmd` |
| ch. Running | `running-the-pipeline.qmd` |
| ch. Register | `indicator-register.qmd` |
| ch. Profiles | `profiles-and-modes.qmd` |
| ch. Vendoring | `vendoring-and-updates.qmd` |
| ch. New repository | `40-new-repository.qmd` |
| ch. Roles | `21-roles-and-modes.qmd` |
| ch. IO | `31-io.qmd` |
| ch. API | `32-external-api.qmd` |
| ch. Aggregation | `33-aggregation.qmd` |
| ch. Examples | `34-worked-examples.qmd` |
| ch. Parity | `parity.qmd` |
| ch. Testing | `testing.qmd` |
| ch. Contributing | `contributing.qmd` |
| Intro | `book/introduction.qmd` |
| App. A | `a-coverage-matrix.qmd` |
| App. B | `b-provenance-schema.qmd` |
| App. C | `c-error-taxonomy.qmd` |
| App. D | `d-function-reference.qmd` |
| Glossary | `e-glossary.qmd` |

**Generated tables.** Files under `book/_generated/` are never edited by hand. Change the source (`book/_data/coverage.json`, `conformance/cases/*.json`, `examples/`), then run `sh tools/docs-tables`.

---

## 1. Summary

The roadmap's direction is sound, but #447 cannot be used as a checklist in its present form. Eleven things need correcting.

1. **A ticked gate no longer holds.** "Every function has a parity case or a registered gap" was true on 6 December. Since v0.16.0, three function-language cells have neither.
2. **The adoption gate is worded four ways.** "Sector" in one place, "repository" in another. Under the "sector" reading DW-Production has already met it; under the "repository" reading it has not started.
3. **"The pilot" now means two different things.** The handbook describes a `dw_run()` pilot on gn and cpd. The pilot that actually ran, on 20 December, covered the seven approved sectors.
4. **The next release is not the breaking clean-up.** `develop` already carries `dw_run()`, the run log and the indicator register. #447 never mentions them or their issue (#462).
5. **One breaking change is missing** (#455), and one item listed as breaking is not (#261).
6. **#447 points #336 at content #336 does not hold.** The key-check rule #447 quotes is nowhere in that issue.
7. **The three "#320 decisions" do not match #320's own list.**
8. **One "not gate" is unsafe as written** (#32 proposes a default that would break consumers after 1.0).
9. **Three issues that gate 1.0 carry an "on hold" banner or a stale milestone** (#334, #336, #15).
10. **The handbook does not carry the roadmap.** ch. Versioning names only the pilot, the second consumer, `dw_publish()` and parity. The field check, the breaking list, the quiet cycle and the scope of the promise exist only in #447.
11. **A real login name appears in ten handbook examples.** This is independent of the roadmap and can be fixed now.

Section 2 gives the evidence. Section 3 is the corrected sequence, with the handbook changes for each step. Section 5 lists the decisions that belong to the toolkit's lead.

---

## 2. Corrections to #447 as written

Applied to #447 on 21 December 2026, after v0.17.0: rows 1, 2, 7 and 15 as done; rows 3 to 6, 8, 11, 14, 16 and 18 by naming the decision each waits on; rows 9, 10, 12, 13 and 17 as written here. The changes to other issues are not made yet: #15's milestone and title (row 5), #334's banner and scope (row 6), the boxes of #363 and #320 (rows 8 and 11), Stata in #307 and #261 (rows 9 and 12) and an issue for Stata's key check (row 10). #338 and #340 were rewritten to what remains on 25 December 2026 (row 17).

| # | What #447 says | What is true on `98f1cee` | Correction |
|---|---|---|---|
| 1 | "The plan is v0.16.0 (Stata parity), then v0.17.0 (the breaking clean-up)" | v0.16.0 shipped on 14 December. `develop` holds additive, R-only features: `dw_run()`, `dw_log_output()`, `dw_log_compare()`, `dw_indicator_register()`, plus the ILO fix. No file in the repository names v0.17.0. | State the order: v0.17.0 releases what is on `develop`; the breaking clean-up follows as v0.18.0. Renumbering costs nothing: the deprecation messages say "a later minor release". |
| 2 | [x] parity gate "met 6 December 2026" | `book/_generated/parity-functions.md`: `dw_api_fetch` has **none** for Stata (:33); `dw_require_no_api` has **none** for R and Python (:36). Footer (:63): "R 55 of 56; Python 48 of 49; Stata 49 of 50". Cause: `conformance/cases/reviewer_refuses_api.json:27` still says "Stata has no dw_api_fetch", with `"gaps": {}` (:28). | Untick. Say "met on 6 December; reopened by v0.16.0; must hold on the 1.0 commit". No tool fails on a **none** cell, so add one (step 0). |
| 3 | "The first sector pilot lands" | README.md:590 and ch. Versioning :156, :160 say "the `ed` sector pilot". #447 drops `ed`. ch. Running :8 uses "pilot" for the `dw_run()` trial on gn and cpd. | Name the pilot and say what "lands" means (see decision D2). |
| 4 | "A second consumer vendors the helpers without modification" | Four wordings: "second consumer" (#447); "a second sector" (README.md:590, ch. Versioning :156, :161); "a second, independent consumer" with two candidate repositories (ch. Versioning :161, :163); "a second repository" (ch. Vendoring :224). | Pick one. If "sector" is meant, DW-Production meets it today: seven sectors run on v0.16.0 with `local_edits: []`. If "repository" is meant, name the repository. |
| 5 | `dw_publish()` gate is among "Gates already set (README version table …)" | README.md:590 does not mention `dw_publish()`; only ch. Versioning :165 does. Issue #15 has the open milestone "v0.5.0" and the title "[future]". The stub exists in all three languages. | Say "handbook only". Clear #15's milestone and title. Decide gate or experimental (D3). |
| 6 | "The Stata field check passes on a sector laptop (#334)" | #334 carries the banner "On hold (2026-12-06)" and the title "merged in #351; field check … before the next release". v0.16.0 shipped without the check. The check covers only the helpers behind `dw_save` and `dw_collaboration`, not the 42 commands v0.16.0 added (≈, reviewer's reading). | Give the field check its own issue, or rewrite #334: remove the banner, state the scope, name who runs it (D7). |
| 7 | "The breaking changes are done before 1.0, in v0.17.0" | See row 1. | "in v0.18.0". |
| 8 | #363: "remove the fourteen old names and `dw_regions()`, or decide that they stay throughout 1.x" | Accurate: 14 warning aliases in R and Python; `dw_regions()` in R only. #363's four acceptance boxes are all unticked although the renames and the name check (`tools/check_names.py`) have shipped. | Keep the wording; tick or close #363's boxes. DW-Production still makes 78 calls to three old names (D4). |
| 9 | #307: "written in a format all three languages read" | Accurate goal. R writes `.rds`, Python `.pkl`. #307's own text says "both languages" and has no Stata part. | Extend #307 to Stata. |
| 10 | #336: "`dw_save` follows `dw_isid` … One missing key is accepted, two are duplicates" | #336 is "[on hold] … phase 2: Stata I/O helpers". Its eight commands all shipped. The quoted rule is not in it (0 hits for "missing key"). The real residue: `dw_save.ado:226` still calls Stata's own `isid`; so does `dw_compare.ado` (≈:116, :172); and `idvars(id, missok)` exists and is now documented (ch. IO :87). | Open a dedicated issue (or rewrite #336) that names `dw_save.ado`, `dw_compare.ado` and the fate of `missok`. |
| 11 | #320: "a whitespace-only CSV cell, one rule for folding strings in comparisons, and when a deposit counts as the first" | #320's "Possible larger follow-ups" are: string fold, first deposit, and the remaining `generate_markdown_report` differences. The whitespace cell sits under "Behaviour (small)". All 18 of #320's boxes are unticked although v0.15.0 closed several (per NEWS; ≈). | Say whether the report differences are dropped. Tick what shipped. |
| 12 | #261 listed under breaking changes | #261 itself says "Without the identity set, behaviour is unchanged". Nothing is settable today (no `dw_user_id`, no `CSO_USER_ID`). Its title says "(R + Python)" but Stata records the user too. | Move to its own line: "decide before the sidecar format is frozen". Extend to Stata. |
| 13 | (absent) | #455: `dw_compare()` in R and Python silently drops a `by` column that is missing (`dw_io.R:2859`, `dw_io.py:2214`) and does not check that keys are unique. The issue says the fix "changes behaviour for callers that rely on the silent drop". | Add #455 to the breaking list. |
| 14 | (absent) | #462 (the run and the register) is open: `action = "check"`, the register seed, Stata steps, and the Python and Stata ports are not built. | Say whether any of these gates 1.0, and whether `run_plan.yml` and the register schema fall under "formats" (D10). |
| 15 | (absent) | #476 (the run summary says "0 UNVERIFIED" and then "3 output(s) … UNVERIFIED") and #474 (a missing Python test dependency skips a file silently) are open. | List both as fixes to take in v0.17.0. |
| 16 | Not gates: #32 | #32 has the open milestone "v0.4.3" and proposes that `dw_use()` verifies provenance by default and fails on a missing sidecar. Its own label text is `breaking-change-after-v0.5.0`. | Not safe as written. Rescope to opt-in, or move to the breaking list (D5). |
| 17 | Not gates: #338, #340 | Both carry "[on hold]" titles; most of each shipped in v0.16.0. #338 depends on #307, which is a gate. #340's residue adds a new kind of manifest entry, and #447 puts the manifest format under the promise. | Rewrite both to what remains. State in the scope that a new manifest entry kind is a MINOR change. **Done:** #447's scope has said since 21 December that a new manifest entry kind is a MINOR change; on 25 December #338 and #340 were rewritten to what remains, and "[on hold]" left their titles. |
| 18 | Not gates (absent) | #454 (one folder per language) and #456 (`dw_apply_time_window` by group) are additive. #454 has one open choice: the default layout for new projects. | List both as not gates; take #454's default before 1.0 (D8). |

---

## 3. The corrected sequence

Each step lists what it contains, then the handbook changes: what to **add**, **change** or **remove**, and where.

### Step 0. Fix now: text that is already wrong

These do not wait for a release. They are wrong on `98f1cee` today.

**Outside the handbook**

- Edit #447 as section 2 lists.
- `conformance/cases/reviewer_refuses_api.json:15, :27, :28`: record what each language runs, and add cases or registered gaps for the three **none** cells.
- Make the tables fail on a **none** cell (`book/_scripts/gen_tables.py --check`, or `tools/certify`), so the parity gate is held by a machine.
- `r/R/dw_run.R:185`: the reason given for the missing `check` action ("comes with the indicator register (#462)") is stale; the register has merged.
- `stata/field_check/README.md:12`: "Before the next release" is stale.
- `NEWS.md`, section "Unreleased": entries cite issues (#462 four times, #455, #456, #471, #472) but no pull request numbers (#461, #463 to #466, #473). ch. Versioning :60 asks for both.

**Handbook**

| Action | Where | What |
|---|---|---|
| CHANGE | ch. Versioning :152 to :169, "The road to v1.0.0" | Restate the gates as the corrected #447 lists them. One wording for the pilot and for the second consumer. |
| CHANGE | ch. Versioning :167 | "every function in the coverage table has at least one case" reads as present tense. Say it was met on 6 December, was reopened by v0.16.0, and must hold on the 1.0 commit. |
| CHANGE | ch. Versioning :165 | Drop the quotation "light up automatically when v0.5.0 lands" and the phrase "planned v0.5.0"; cite #15; say the stub exists in R, Python and Stata, not only `r/R/dw_publish.R`. |
| CHANGE | ch. Versioning :7 | The `dw_save` / `dw_publish` split is not "the subject of the IO and external-API contract chapters". It is in ch. Roles :211, "The publisher and `dw_publish`". |
| CHANGE | ch. Vendoring :224 | "a second repository" becomes the agreed term. |
| CHANGE | ch. Running :8, :274, :282 | "a pilot on two sectors, gn and cpd" becomes what ran: on 20 December 2026, the seven approved sectors, in reviewer mode, on a branch. All 32 output files matched the project conductor's. |
| CHANGE | Intro :17 | "five capability families. Part III gives each family its own chapter": the families' chapters are in Part II (Intro :111 says so). |
| CHANGE | Intro :113 | The Part III summary omits its two new chapters, ch. Running and ch. Register. |
| CHANGE | ch. Register :12 | "How the run uses the register … come in the next steps" contradicts :237, "Every `dw_run()` call already reads the register". |
| CHANGE | ch. Profiles :265, :269, :413, :649 | "run driver", "sector drivers" and "the conductor" predate the terms the same chapter defines at :485: project conductor and sector conductor. Keep `0_execute_conductor.R` at :269 only as a named legacy file; it is real in two DW-Production sectors. |
| CHANGE | ch. Vendoring :120 | The list of files that need other files omits `dw_run.R`, which needs `dw_log.R` and `dw_indicator_register.R` (`r/R/README.md`). |
| CHANGE | App. B :120, :169, :190; ch. Roles :241, :337, :345, :350; ch. Profiles :17, :19, :21 | A real login name appears in the examples. Replace with a placeholder such as `jdoe`. #261 lists source files only, so add these to it or fix them directly. |
| ADD | ch. Parity :203, "In the release checklist" | A rule: no **none** cell remains in the function table at a release. |

### Step 1. v0.17.0: release what is on `develop`

**Contents.** The run (`dw_run()`, `dw_run_scope()`), the run log (`dw_log_output()`, `dw_log_compare()`), the indicator register, the ILO version pin and credential redaction (#473), and the handbook sweep (#463). R only for the run, the log and the register; the Python and Stata gaps are registered.

**Before the tag.** Fix #476 and #474. Complete step 0. Bump the version stamps (README table, `r/DESCRIPTION`, `python/pyproject.toml`, `stata/cso_toolkit.pkg`, `CITATION.cff`, `.zenodo.json`; ≈, not re-read).

**What a consumer sees.** No R export is removed. Five files under `r/R/` change: `dw_log.R`, `dw_run.R` and `dw_indicator_register.R` are new; `dw_api.R` and `README.md` change. One default moves: Python's ILO request goes from the latest version to "1.0".

**Evidence from DW-Production.** The pilot vendored the three new files with `local_edits: []`, removed the profile's own two log functions, and ran `dw_run()` against the project conductor. Both runs wrote the same 32 files. DW-Production will re-vendor from the tag before it opens its pull requests.

| Action | Where | What |
|---|---|---|
| CHANGE | Intro :17; Glossary :3; README.md version table | Release stamps: "currently v0.16.0" and "as of `cso-toolkit` v0.16.0 (2026-12-14)". |
| ADD | Intro :19 to :23 | The run, log and register functions as a family, marked R only. |
| CHANGE | ch. Running :8, :154; ch. Register :195, :231, :237 | Replace "a later pull request of #462" and "the next step of #462" with what v0.17.0 ships and what it does not: the `check` action, the register seed, Stata steps, Python and Stata ports. |
| CHANGE | ch. Running :204, :256; ch. Profiles :538 | With #476: the sample console line "0 UNVERIFIED (missing output / skipped or failed comparison)" and the "Unverified" row of the verdict table must match the corrected summary. |
| ADD | ch. New repository :101 | `vendor = TRUE` copies none of `dw_log.R`, `dw_run.R`, `dw_indicator_register.R`. Say how to add them (the `add` argument of the update, or a character vector). |
| ADD | Glossary | Entries: run plan, node, project profile, project conductor, sector conductor, step script, indicator register, verdict. None exists today. |
| CHANGE | Glossary :59, "Domain" | Defined for microdata only; the run plan uses "domain" for a group of indicators. |
| ADD | App. C | The refusals of `dw_run()`, `dw_log_compare()` and the register. The appendix has none today. |
| ADD | ch. Contributing (≈:119) | The line that installs the Python test dependencies, with #474. The chapter has no install line. |
| CHANGE | ch. Versioning :133 | "each change with its tests, handbook update and `NEWS.md` entry" against #462's decision to document in a separate thread. Say which rule holds at a release. |
| CHANGE (optional) | `book/_data/coverage.json` (≈:12 to :17) | The six new functions sit under "IO contract". A family of their own would match the two chapters. Regenerate. |

### Step 2. The gates that need people

These run in parallel with steps 1 and 3. None needs a release.

#### 2a. The pilot

**State.** Undefined (section 2, row 3). If it means "the `ed` sector runs on the toolkit as published", DW-Production's `dev` meets it: `ed` is one of seven sectors run by the project conductor on v0.16.0 with `local_edits: []`. If it means the `dw_run()` pilot, that ran on 20 December and passed, and "lands" would be DW-Production's adoption pull requests merging.

| Action | Where | What |
|---|---|---|
| CHANGE | ch. Versioning :156, :160 | Record which pilot, the date, and a link to the consumer's manifest. |
| CHANGE | README.md:590 (not handbook) | The same wording. |

#### 2b. The second consumer

**State.** Depends on the word chosen (section 2, row 4). ch. Versioning :163 names two candidate repositories, `UNPD-Population` and `datalib-dev`. Neither vendors the toolkit yet (not checked here).

| Action | Where | What |
|---|---|---|
| CHANGE | ch. Versioning :161, :163 | Record which consumer, the date and the manifest link. Remove "The candidate downstream consumers named in the strategy docs" once one is chosen. |
| CHANGE | ch. Vendoring :224 | The sentence becomes past tense. |

#### 2c. Live `dw_publish()` (#15)

**State.** A dry-run stub in R, Python and Stata. #15 was last touched on 1 June.

If it is built:

| Action | Where | What |
|---|---|---|
| CHANGE | ch. Roles :207 (table row "dry-run stub today"), :219 | Describe live submission: authentication, what is sent, what happens on a repeat. |
| CHANGE | Glossary :137 | "`dw_publish()` so far supports only a dry run". |
| CHANGE, REMOVE | ch. Versioning :7; :165 | Drop "a dry-run stub today"; remove the "One marquee prerequisite" paragraph. |
| CHANGE | ch. Examples :64 to :68, use case G | Show a live call beside the dry run. |
| ADD | App. B; App. C | The sidecar fields a submission writes, and the errors of a live submission. Their names come from #15's design and are not fixed yet. |
| CHANGE | `conformance/cases/` (the publish case); `book/_data/coverage.json` | Regenerate the parity and function tables. |

If it is declared experimental instead:

| Action | Where | What |
|---|---|---|
| ADD | ch. Versioning, scope section (step 5); ch. Roles :211 | "`dw_publish()` is outside the 1.0 promise: its arguments and behaviour may change in a minor release." |
| REMOVE | ch. Versioning :165 | The "outstanding before 1.0" paragraph. |

#### 2d. Parity, re-met

**State.** Not met (section 2, row 2). Step 0 fixes the three cells and adds the rule.

| Action | Where | What |
|---|---|---|
| CHANGE | ch. Versioning :167 | Give the date it was re-met. |

#### 2e. The Stata field check

**State.** Not run. The handbook never mentions it (no hit for "field check" in `book/`).

| Action | Where | What |
|---|---|---|
| ADD | ch. Parity, after :40, "Stata's own suites" | A paragraph: what the field check covers, where it passed (operating system, Stata version and edition), and that it is not part of the certificate. |
| CHANGE | App. A :214 | "Stata is the only sibling whose tests do not run in CI": add the platforms it has been run on. |

### Step 3. v0.20.0: the breaking clean-up

Every item here changes what a consumer's code does. Each needs a "Migration" note in NEWS (ch. Versioning :64).

This step was v0.18.0 when the review was written. On 22 December `develop` was released as v0.18.0 instead, with item 3e, and the rest of the step moved to v0.19.0. On 23 December `develop` was released as v0.19.0, with item 3c, and the rest moved to v0.20.0, which is now reserved for it (section 7). On 28 December the lead moved 3b (#307) and 3f (#261) to v0.21.0, so v0.20.0 carries the rest of the step.

#### 3a. Old names (#363)

**Breaks.** R and Python scripts that still call an old name stop. Stata is unaffected. DW-Production makes 78 such calls: `aggregate_data()` 60, `aggregate_data_v2()` 7, `generate_markdown_report()` 11.

If the names are removed:

| Action | Where | What |
|---|---|---|
| REMOVE | ch. Aggregation :466 to :472, "Old names"; :13 | The section and its badge; the clause about old names at :13. |
| CHANGE | App. D :15 | "removed in v0.20.0; see NEWS". |
| REMOVE | App. A :43 | The parenthesis on old names and `dw_regions`. |
| CHANGE | Intro :21 | Drop "(the earlier `dw_aggregate_data` and `dw_regions` are kept for back-compat)". |
| REMOVE | ch. Examples :16; ch. Testing :118 | The old-name exceptions. |
| CHANGE | ch. Contributing :143 | Add that the v0.16.0 old names were removed, and the rule for 1.x. |
| CHANGE | `book/_data/coverage.json`; `conformance/cases/regions_old_name.json` | Delete the `dw_regions` rows and the case; regenerate. |

If they stay through 1.x:

| Action | Where | What |
|---|---|---|
| CHANGE | ch. Aggregation :470, :472; App. D :15 | "removed in a later minor release" becomes "kept throughout 1.x; removal needs 2.0". |
| CHANGE | ch. Contributing :143 | "The old name stays for at least one minor release" becomes the 1.x rule. |

#### 3b. Language-neutral API caches (#307)

**Moved to v0.21.0** (28 December; section 7).

**Breaks.** Calls that pass `ext = "rds"` or `"pkl"`, code that relies on the returned object type, and reviewers reading existing `.rds` or `.pkl` caches in the deposit, unless old caches are still read or are refreshed once.

| Action | Where | What |
|---|---|---|
| CHANGE | ch. API :17 | "`dw_api_cached(api, cache_key, ext = "csv")`" and what it says about RDS and pickle caches. |
| CHANGE | ch. API :117 | "default to RDS in R and pickle in Python". |
| CHANGE | ch. API :232 | "Stata cannot read those" becomes: every default cache reads in all three languages. |
| ADD | ch. API :202, "The cache and its provenance" | A migration note for caches written before v0.21.0. |
| CHANGE | `book/_scripts/gen_tables.py:369`; ch. API :95 (includes the generated key table) | The footer "not an `.rds` or `.pkl` one" and the "Default cache format" column; regenerate. |
| CHANGE | App. A :181 | "Parquet, `.rds` and `.pkl` are out of reach in Stata": add that API caches no longer use them. |
| CHANGE | ch. IO :35 | Only if Stata gains JSON or text reads. |

#### 3c. Stata's key check (new issue, replacing the #336 pointer)

**Breaks.** Stata only. A save with one missing key, which stops today, would write. `idvars(x, missok)` breaks unless kept.

| Action | Where | What |
|---|---|---|
| CHANGE | ch. IO :87 | "Stata's `dw_save` uses its built-in `isid` … unless `idvars()` carries `isid`'s `missok` option". |
| ADD | ch. IO :277 to :286, `dw_isid` | A Stata tab (the section shows R and Python only) and the missing-key rule. |
| CHANGE | App. C (≈:252 to :258) | The quoted Stata message "do not uniquely identify the dataset (or contain missing)". |
| CHANGE | `book/_data/coverage.json` (≈:110), note on `dw_isid` | Regenerate. |
| CHANGE | `examples/a-produce-an-indicator/stata.do` (≈:59) | It calls Stata's own `isid`. Regenerate the use-case table. |

#### 3d. The cross-language differences (#320)

**Breaks.** All three: cell values on read, comparison verdicts, and an unreadable reference file becoming an error where it was a warning.

| Action | Where | What |
|---|---|---|
| ADD | ch. IO, "Reading: `dw_use`" (≈:158) | The rule for a whitespace-only cell. `book/` has no mention of it. |
| CHANGE | ch. IO :418, :462 | Wrong today: they say all three languages fold only `""`, `"NA"`, `"N/A"`, `"NULL"` and `"."`. Python also folds `"nan"` and `"None"` (`dw_io.py:2045`). State the one rule. |
| CHANGE | ch. IO :459, "Key columns" | If key folding is unified with Stata. |
| CHANGE | ch. IO :464 | "In R and Python a missing or unreadable reference path is also a first deposit". |
| CHANGE | ch. Running :236 | "a missing deposit": check against the new first-deposit rule. |

#### 3e. `dw_compare()` keys (#455)

**Breaks.** R and Python callers that rely on a missing `by` column being dropped, or on duplicate keys being joined.

| Action | Where | What |
|---|---|---|
| CHANGE | ch. IO :455 | "The languages differ in four ways": today there is a fifth (Stata refuses, R and Python do not). After the fix, state one rule at :418. |
| CHANGE | ch. Running :236 | "It does not compare when a `by` column is missing … (#455)": `dw_compare()` itself then refuses, so the sentence shortens. |
| ADD | App. C, section 4 (:211) | The two new refusals. |
| CHANGE | ch. New repository :412 | Check that the example's `by` identifies rows. |

#### 3f. The recorded identity (#261): a decision, not a break

**Decided on 23 December, moved to v0.21.0 on 28 December** (section 7).

**Decide before the sidecar format is frozen.** If projects may set the identity:

| Action | Where | What |
|---|---|---|
| CHANGE | App. B :44 (`user` row), :224 | The order of sources, and that `fetched_by`, `pulled_by` and `by` record the same identity. |
| CHANGE | ch. Roles :273 | "The guards tell producers apart by the operating-system user name": add what happens when a producer sets the identity mid-project. |
| ADD, CHANGE | ch. Profiles :14 to :21; :713 | The new key in the configuration example; the table row. |
| CHANGE | ch. Vendoring :204 | The `pulled_by` row. |

If not: close #261 with the reason. No handbook change beyond step 0's placeholder fix.

### Step 4. The quiet cycle

**State.** Defined nowhere but #447: no length, no list of consumers, no rule for what restarts it.

| Action | Where | What |
|---|---|---|
| ADD | ch. Versioning, "The road to v1.0.0" (:152) | The definition: which release, which consumer repositories, how long, what counts as a breaking fix, and what restarts the clock. Then its outcome. |
| CHANGE | ch. Versioning :129, "The release, step by step" | Only if 1.0 gets a release candidate. |

### Step 5. v1.0.0: the scope is written down, then the tag

**State.** #447's scope list and the handbook's disagree. #447: exported functions, defaults and refusals, sidecar and manifest formats, parity certificate. ch. Versioning :11: function names, signatures, sidecar schema, error-envelope shape. ch. Versioning :27: "the exported `dw_*` functions", which leaves out `cso_toolkit_*` and `create_*`.

| Action | Where | What |
|---|---|---|
| ADD | ch. Versioning, new section "What 1.0 covers" | One list. Covered: exported functions and their signatures, defaults, refusals and the error envelope, the sidecar and manifest formats. Say explicitly whether these are covered: `run_plan.yml`, the register schema, `dw_publish()`, R-only functions. Not covered: internal helpers; Stata in CI (#133). Rules: relaxing a refusal is MINOR; a new manifest entry kind is MINOR. |
| CHANGE | ch. Versioning :11, :27 | Point to the new section in place of the two older lists. |
| CHANGE | ch. Versioning :15 (MAJOR row), :22, :154, :169 | Rewrite for after 1.0: "deliberately still in its `0.x` line", "anything goes below `1.0.0`". |
| CHANGE | ch. Vendoring :582 | "while the toolkit is in its `0.x` line, a breaking change can ride in a minor release". |
| CHANGE | ch. Contributing :143 | The rename rule under 1.x. |
| CHANGE | Intro :17; Glossary :3 | Release stamps. |
| CHANGE | README.md:590 (not handbook) | The row, and a short scope section. |

---

## 4. Not gates

These can land in any 1.x release, with the conditions shown.

| Issue | Safe after 1.0? | Handbook changes when it lands |
|---|---|---|
| #32 provenance integrity chain | **No, as written.** Yes if verification is opt-in. | CHANGE App. B (new fields); ch. IO (`dw_use` arguments); `23-provenance-and-errors.qmd`; App. C section 4 (:211). |
| #82 `dw_is_canonical` pattern from the profile | Yes, if the built-in pattern stays as the fallback. | CHANGE ch. IO (`dw_is_canonical`); ch. Profiles (≈:674). |
| #133 Stata in CI | Yes. No consumer effect. | CHANGE App. A :214; ch. Parity :20; ch. Contributing :127. |
| #338 more API sources in Stata | Yes, after #307 (step 3b). | CHANGE ch. API :232; App. C :146; `gen_tables.py:369`. |
| #340 vendoring the Stata `.ado` copy | Yes, once the scope says a new manifest entry kind is MINOR. | CHANGE App. A :148 ("a Stata `.ado` copy is still updated by hand"); ch. Vendoring :355, :622, :631. |
| #347 scaffolders vendor the Python package | Yes, if it stays an option. | CHANGE ch. New repository :101; ch. Vendoring (the `cso_toolkit/` entry). |
| #358 `dw_use` reads `.xlsm` | Yes. Additive. | CHANGE ch. IO :23, :34; App. A :170; App. C :137, :141, :146. ADD a parity case. |
| #454 one folder per language | Yes, apart from the default for new projects (D8). | ADD ch. Vendoring, a section "One folder per language" after "Vendoring the helpers" (≈:104). CHANGE ch. Vendoring :171, :631; ch. Profiles :677 (`dwFunct` row); ch. New repository :101. Fix `stata/README.md` (≈:89). |
| #456 `dw_apply_time_window` by group | Yes. The argument is optional. | CHANGE ch. Aggregation :54 ("One row per country, not one per indicator"); REMOVE the workaround at :397 and :399; CHANGE `examples/b-regional-aggregates/`, regenerate. |
| #462, the rest of the run and register | The lead's decision (D10). | See step 1, row "ch. Running :8, :154". |

---

## 5. Decisions for the toolkit's lead

Each is stated with a recommendation where the evidence supports one.

| # | Decision | Recommendation |
|---|---|---|
| D1 | Release `develop` now as v0.17.0 and move the clean-up to v0.18.0? | Yes. The features are additive, DW-Production's pilot passed on them, and renumbering changes only #447's text. |
| D2 | What is "the pilot", and what does "lands" mean? | The `dw_run()` pilot in DW-Production; "lands" when its two adoption pull requests merge into `dev`. It is the only pilot with a recorded result. |
| D3 | `dw_publish()`: a gate, or experimental outside the promise? | Experimental. #15 has not moved since June, and a gate with no owner blocks 1.0 indefinitely. |
| D4 | Old names: remove in v0.20.0, or keep through 1.x? | Keep as warning aliases through 1.x. DW-Production alone has 78 calls across 11 sector folders, and database managers are still moving to the toolkit. |
| D5 | #32: rescope to opt-in, or take the default-on verification before 1.0? | Rescope to opt-in, and leave it a not-gate. |
| D6 | Second consumer: "sector" or "repository", and which one? | "Repository". It is the stricter test and what ch. Versioning :163 argues for. The candidate is the lead's to name. |
| D7 | Who runs the Stata field check, and does it cover all v0.16.0 commands or only the first helpers? | No recommendation; it depends on who in a sector team has Stata and the time. |
| D8 | #454: which layout do new projects get by default? | One folder per language. DW-Production already uses `00_functions/R/`. |
| D9 | #320: are the `generate_markdown_report` differences dropped from the 1.0 list? | The lead's call; #447 dropped them without saying so. |
| D10 | #462's remainder (`check`, the seed, Stata steps, Python and Stata ports): gate or 1.x? Are `run_plan.yml` and the register schema inside the promise? | 1.x for the remainder. Mark the run plan and the register schema as outside the promise until a second repository uses them. |
| D11 | The quiet cycle: how long, which consumers, what restarts it? | Four weeks on DW-Production and the second consumer; any release with a "Migration" note restarts it. |

---

## 6. What this review did not establish

**Findings dropped because #463 fixed them** (no hits on `98f1cee`):

- ch. Parity "Python's one gap is `dw_regions`".
- App. A "one R export it lacks", "not ported back to Stata", and the callout "no separately callable `dw_isid`".
- App. C "not exposed as a standalone command".
- The example headers "Stata has no … commands".
- The generated footer "Stata reads any cache".
- `missok` undocumented (ch. IO :87 now documents it).

**Not re-read on `98f1cee`** (reported by a reviewer at `16e1a8a`):

- The version stamps in the ten non-handbook files.
- #462's body text and its plan link (`docs/dw-run-plan-2026-12-18.md` exists only on branch `feat/dw-run`).
- Whether the field check covers only the first helpers.
- The `coverage.json` line numbers.
- That only use cases A, C and E have a `stata.do` was confirmed (three files); whether any text still claims every example runs in every language was not.

**Not run.** Nothing was executed in cso-toolkit. Three behaviours rest on reading the code only: Stata's handling of a whitespace-only cell; what Stata's `isid, missok` accepts; and the error code Stata returns for non-unique keys in `dw_compare`.

**Not checked.** Whether `UNPD-Population` or `datalib-dev` vendors the toolkit today.

---

## 7. Status

Updated with each pull request that carries out a step. Dates are in 2026.

**Since the review was read (`98f1cee`).**

- #476 is fixed (#481): the run summary counts each kind of unverified finding. Step 1's row on ch. Running :204, :256 and ch. Profiles :538 is done with it.
- #474 is fixed (#490): with `CSO_STRICT_DEPS=1`, which CI and `tools/check --full` set, a missing Python test dependency fails instead of skipping. Step 1's row on ch. Contributing is done with it.
- **v0.17.0 is released** (21 December): tag `v0.17.0` at `main` 9db6329, preparation #492, release #494, parity certificate `bd6e738e178c`.
- **#447 is rewritten** (21 December) with the corrections of section 2 and a status at its head.
- #478 is fixed (#496): the parity case `use_blank_text_cell` checks an `NA` cell in all three languages.
- **v0.18.0 is released** (22 December): tag `v0.18.0` at `main` af14db3, preparation #506, release #508, parity certificate `36bbbe5afcac`. It carries step 3e, `dw_compare()`'s keys (#455, #498), and `dw_indicator_register_seed()` (#500, #501).
- #479 corrected Part V of the handbook, the glossary and App. B. Line numbers in those files have moved; re-read each one before editing.
- #512 is fixed (#514, 22 December): Stata's `dw_save` and `dw_compare` check their keys with `dw_isid`, as R and Python do. Step 3c is done with it.
- **v0.19.0 is released** (23 December): tag `v0.19.0` at `main` c2d1a12, preparation #521, release #523, parity certificate `31b7b6759dfd`. It carries step 3c, Stata's key check (#512, #514), the register's `layout:` (#517, #518), and the placeholder login name in examples (#519, part of #261).
- **v0.19.1 is released** (23 December), the first patch release on the v0.19 line: tag `v0.19.1` at `main` 9d0a055, preparation #530, release #532, parity certificate `baa0d29aec4a`. It makes the region release of 22 December 2026 the default of `dw_groupings()` (#526) and adds the live parity case `region_map_live` (#527). Neither is a step of this plan. #528, which makes `dw_groupings()` check a fetched release file against the commit that `ref` names, shipped in v0.19.3 (below). It adds no argument, so it is a fix, which the version rule sends to a patch. It was rewritten on 24 December, having first proposed a SHA-256 argument, and moved from v0.20.0 to a patch the same day, once v0.19.2 had shipped the new features that were waiting on `develop`.
- **v0.19.2 is released** (24 December), the second patch release on the v0.19 line: tag `v0.19.2` at `main` d0ddf7f, preparation #537, release #540, parity certificate `c9c4ea310b4f`. It adds two options for the indicator register, both in R (#534): `register/` and `generated/` can sit together in a `_system/` folder, and `dw_indicator_register(write = TRUE)` can write a comparison table for each sector. Its release notes say that nothing existing code returns changes.
- **v0.19.3 is released** (25 December), the third patch release on the v0.19 line: tag `v0.19.3` at `main` f8f9107, preparation #548, release #550, parity certificate `0c5725dbcbc0`. It makes `dw_groupings()` check a fetched release file against the commit that `ref` names (#528, #546), with no new argument; Stata, which does not fetch, is a registered gap in the new parity case. It also carries the `WB_INCOME` examples (#542), the help's pinned-release example (#544) and the handbook's table of region releases (#538).
- **v0.19.4 is released** (25 December), the fourth patch release on the v0.19 line: tag `v0.19.4` at `main` 2360db9, preparation #555, release #557, parity certificate `edc74b6ffd35`. It makes `dw_use()` refuse the region release file's URL and name `dw_groupings(ref = )` instead (#552, #553), so that the file is not frozen without the commit check; it adds the parity case `use_region_release_url`. It is not a step of this plan.
- **Step 3d is done** (#320, 25 December): decision D9's rules in R, Python and Stata, for v0.20.0. A cell of whitespace only (the Unicode White_Space set, written out in each language) reads as missing in every column, and a number column with one stays numeric; comparisons trim that set and fold only `""`, `"NA"`, `"N/A"`, `"NULL"` and `"."`; only a missing reference file is a first deposit, and one that exists but cannot be read stops, in Stata too, which stopped on a missing one. Stata's `dw_use` also reads a CSV or TSV as UTF-8: left to guess, it read a no-break space as two Latin-1 characters in some sessions. New parity cases `use_whitespace_cell`, `compare_fold_spaces` and `compare_ref_unreadable`. Key folding was not unified with Stata, so the row on ch. IO "Key columns" needs no change. Of #320's own list, the items in the same code were already done on `develop` (the tests of #314, the wording and fixtures of #315, the report wording of #318); #309, #311, #312, #313, #317 and the stale QA README were checked the same day and found done already, by #355 (8 December) and #559, so #320 was closed on 25 December. Two read differences found on the way are left for the lead: pandas reads about a dozen spellings, such as `nan`, `None`, `NULL` and `N/A`, as missing where R and Stata read only `NA`; and R's `fread` strips spaces around an unquoted value, which Python and Stata keep. Neither changes a comparison, which trims and folds both sides, but both change what `dw_use` returns.
- **Step 3a is done** (#363, 25 December), for v0.20.0. The fifteen old names, the fourteen renamed in v0.16.0 and `dw_regions()`, are removed. In R each stays as a stub that takes only `...` and stops with an error of class `defunctError` naming its replacement. In Python they leave `__all__`, and using one raises `RemovedNameError`, an `ImportError`, with the same message; four of them are also the names of modules, so `hasattr()` finds those four and raises for the other ten. `conformance/removed_names.json` is the one list of removed names: `tools/check_names.py` checks the stubs and `__all__` against it, and the handbook's tables read it. The second alert is a scan: `cso_toolkit_update()` and `cso_toolkit_check(quiet = FALSE)`, in R and Python, list a project's calls to the names the target release removes (file, line, old name, new name) and leave out names the project defines itself; they rename nothing. The update lists them in its plan, its result and its pull request body. The check reads the list from the release tag, so it needs the network, and reviewer mode skips it. Stata's update does not scan, since Stata never had these names; the gap is registered in the new parity case `removed_names_scan`. The parity case `regions_old_name` is retired. A scan of DW-Production's `dev` with the new code (25 December) finds 25 calls in 18 files (D4 below).
- **#580 is added for v0.20.0** (27 December). `dw_save()`'s reviewer's check, from #575 (merged into `develop` through #582 on 27 December, not yet released), lists as not rerun every deposited file in the folder that has a provenance record and no entry, older vintages included, and never drops an entry, so a review of only the latest vintage cannot read `reproduces`. The chapter Reading and writing data says so: delete the review file to start afresh. #580 scopes the list by the vintages the reviewer reran and drops entries whose file is gone, in R, Python and Stata, and keeps the guarantee that a rerun of some of a folder's files cannot read as a review of all of them. It changes what the check reports, so it waits for v0.20.0. It is not a step of this plan. Done on 27 December (#588), on `develop`, not yet released: the review file names the parts of the folder it covers (`covers`) and the deposit's other parts (`not_covered`), and drops an entry whose file has left the sandbox.
- **#307 and #261 move to v0.21.0** (28 December), on the lead's word: v0.20.0 ships without steps 3b and 3f. Both are decided, #307 on 22 December (below) and #261 on 23 December (a settable identity in R, Python and Stata; a producer who sets it in a multi-producer project makes one `takeover` save, with no alias). Both shipped in v0.21.0 on 29 December. #447, #307, #261 and #338 say so.
- **v0.20.0 is released** (28 December), the breaking clean-up: tag `v0.20.0` at `main` f20ec8f, preparation #597, release #599, parity certificate `1e38af0297a0`. It carries steps 3a and 3d, and #580 and #456, which the entries above call "not yet released".
- **v0.20.1 is released** (28 December), a patch: tag `v0.20.1` at `main` cff2a6e, preparation #611, release #613, parity certificate `0d905449f5cf`. R's `dw_api_fetch()` took `ref =` as an abbreviation of `refresh`, so a file asked for at a named ref came from `main` (#606, #609). It is not a step of this plan.
- **v0.21.0 grew** (28 December). It was then meant to be the last release that may break existing code before 1.0, and to carry every remaining breaking change; v0.23.0 and v0.25.0 followed. #447 holds the full list; the main parts are:
  - step 3b, widened: `dw_api_fetch()` is the one command, `dw_api_cached()` is removed, a copy is checked against the request that made it, and the first call returns the copy read back (#307, #607). `http`, `json_get` and `github_raw` move to open formats. **`wb_indicators` is removed, not converted (#616),** so what this plan says about it, here and in step 3b, no longer holds;
  - step 3f, the recorded identity (#261);
  - one word for each kind of file: `overwrite` for data, `refresh` for Markdown reports, which will name their producer and reviewer (#615);
  - five differences between the languages (#614), one rule for missing values in text files and in Excel (#605), and the arguments R matched to the wrong name (#610);
  - a replaced frozen fetch is kept (#601), records name the language that wrote them (#600), and the first warnings carry codes (#602);
  - one folder per language as the layout for new projects (#454, D8).
- **v0.22.0 is added before 1.0** (28 December): the publisher mode, with `dw_publish()` as its gate (#604), and other additions that break nothing (#603, #608, and the rest of #601 and #602).
- **v0.20.2 is released** (29 December), a patch: tag `v0.20.2` at `main` 68ea661, preparation #627, release #629, parity certificate `a2ac044b6f5c`. It is not a step of this plan.
- **v0.21.0 is released** (29 December): tag `v0.21.0` at `main` ca679c1, preparation #651, release #653, parity certificate `cf80b387473a`. It carries steps 3b and 3f and the rest of the list above.
- **v0.22.0 is released** (30 December): tag `v0.22.0` at `main` 054e403, preparation #687, release #691, parity certificate `494b7a041f6d`. The publisher mode is in it, so that gate is met.
- **v0.23.0 is released** (31 December): tag `v0.23.0` at `main` 6dfce55, preparation #712, release #714, parity certificate `1812f2bf4586`. It says where a file lives, and was added before 1.0 on 30 December because it changes what a record holds.
- **v0.24.0 is released** (31 December): tag `v0.24.0` at `main` 3c18850, preparation #724, release #726, parity certificate `cdf2aca9629e`. A reviewer can replace an old copy on Z: (#680). It is not a step of this plan.
- **v0.25.0 is released** (31 December): tag `v0.25.0` at `main` 4443eb1, preparation #729, release #731, parity certificate `f0bddaa71d67`. `dw_pop()` and the default weights of regional averages use the UN's population (#589). It changes defaults, so it counts among the breaking changes, and with it that gate is met.
- **v0.25.1 is released** (1 January 2027): tag `v0.25.1` at `27824fdb`, certificate `5db731f61d35`. Fixes only: `dw_use()` and `dw_save()` in R work again in projects without `dw_review.R` (#739), with a stricter test of which files each function needs (#744, #745).
- **v0.25.2 is prepared** (1 January 2027). Fixes only: Stata's `net install` works again, in three packages that one do-file installs (#746). Neither release restarts the quiet cycle, which still counts from v0.25.0.
- **#338 and #340 are closed as not planned** (31 December). No Stata user has asked for what remained, and no repository is known to keep a copy of the Stata files. Both can be added after 1.0 without breaking anything.

**Decisions (section 5).** D1 is taken: on 21 December the lead chose to release `develop` as v0.17.0 and to move the breaking clean-up to v0.18.0. On 22 December the lead released `develop` again, as v0.18.0, and moved the rest of the clean-up to v0.19.0. On 23 December the lead released `develop` as v0.19.0 and moved the clean-up to v0.20.0. On 22 December the lead also took three more, which now apply to v0.20.0, on 23 December one about version numbers, and on 26 December D5:

- **D4: remove the old names in v0.20.0,** against this review's recommendation. The review counted 78 calls to three old names in DW-Production. A recount on its `dev` (22 December) found that only 17 of them reach the toolkit's aliases: 6 to `aggregate_data_v2()` and 11 to `generate_markdown_report()`. The 60 calls to `aggregate_data()` use a function DW-Production defines itself, and one of the 78 matches is text inside a message. The names have warned since v0.16.0, three releases. Step 3a follows its "If the names are removed" table. When DW-Production next updates its vendored helpers, it renames the calls the update lists, or defines the names it needs as its own aliases. A scan of its `dev` on 25 December with the code of step 3a finds 25: the 17 in its sector scripts, 7 more to `aggregate_data_v2()` in its tests, and one to `dw_read_provenance()`, which was not among the three names counted before. It confirms that `aggregate_data()` is DW-Production's own.
  - **Two alerts come with the removal** (decided the same day; details in #363). Each removed name stays only as a stub that stops with a message naming its replacement, in R and Python, instead of R's bare "could not find function". And `cso_toolkit_update()` and `cso_toolkit_check()`, in R and Python, list a consumer's calls to removed names (file, line, old name, new name) before anything is vendored, leaving out names the consumer defines itself; renaming the calls stays a human edit. Both are on `develop` (step 3a in the status above): ch. Aggregation's "Old names" describes the stubs, ch. Vendoring and updates the scan, and the "Migration" note in NEWS names both.
- **D9: the rules for #320 (step 3d).**
  - A CSV cell that holds only spaces reads as missing in all three languages. Stata's behaviour, unchecked when this was decided (section 6), was checked on 25 December: Stata kept such a cell in a text column and read a number column with one as numeric.
  - Comparisons trim Unicode spaces and treat `""`, `"NA"`, `"N/A"`, `"NULL"` and `"."` as one missing value, and nothing else. Python stops treating `"nan"` and `"None"` as missing, because "None" can be a real category. R trims Unicode spaces as Python and Stata do.
  - Only a missing reference file is a first deposit. A reference that exists but cannot be read stops the comparison with an error.
  - The remaining `generate_markdown_report` formatting differences are dropped from the 1.0 list. The handbook says the languages write the same content and lists the differences that remain.
- **#307: convert old caches on first read (step 3b, now in v0.21.0).** A cache written before v0.21.0 is read once in the language that wrote it and written in the new format with the same content, with its original fetch time kept in the sidecar. A refresh would replace the frozen data with today's, so it is not the migration path. A reviewer session, which only reads the frozen cache, reads an old one without converting it.
  - **Stata, decided the same day: the `.json` and `.txt` caches stay with R and Python for now.** Stata reads the table caches (`.csv`, `.tsv`), as it reads every such cache today, so `wb_indicators` becomes readable there. Its `dw_api_fetch` stops on a `.json` or `.txt` cache with a message to read it in R or Python, and the gap is registered. The format is what 1.0 freezes, so a Stata reader added later, when a Stata user asks, is a MINOR change; #338 holds that route, starting from the Mata JSON reader the sidecars use (`_dw_json`). A reviewer in Stata still checks these caches by size and SHA-256 with `dw_check_deposit`. Step 3b's row on ch. IO :35 ("only if Stata gains JSON or text reads") therefore needs no change. #307's text now covers Stata.
- **v0.20.0 is reserved for the breaking clean-up** (23 December). Until it ships, fixes go out as v0.19.x patch releases, and new features wait for v0.20.0. v0.19.2 (24 December) was nonetheless a patch with two new options for the indicator register (#534); its release notes say that nothing existing code returns changes. The clean-up had moved three times, from v0.17.0 to v0.20.0, as other releases went out ahead of it. A fixed number keeps #447, this plan and the handbook's references stable, and a patch number tells consumers that take only releases, such as DW-Production, that an update is a fix.
- **D5: #32's check stays opt-in, and #32 is not a gate** (26 December), as this review recommended. `dw_use()` will check a file against its sidecar only when the caller asks, which adds an argument and breaks nothing, so it can land in any release and v0.20.0 does not wait for it. A check that stops by default would have refused every reviewer read of a canonical file without a sidecar, such as an `.rdata` file saved from R (for which `dw_save()` writes none), a raw input from outside, or a file saved before sidecars or with `provenance = FALSE` (Stata: `nosidecar`), and each sector's deposit would first have needed its sidecars written. After 1.0, such a default would need a new major version. #32 is retitled and carries the decision at its head, and #447 lists it under "Not gates" again. Stata's `dw_use` already compares the `datasignature` in a `.dta` file's sidecar and prints a note on a mismatch, which R and Python do not (ch. IO).
- **The remaining decisions were taken on 28 December,** as recommended in section 5 except D3; D7 had no recommendation there.
  - **D2:** the pilot is the `dw_run()` pilot in DW-Production, and it lands when its two adoption pull requests merge into `dev`. DW-Production pull request 450, which carries the pilot's branch, and pull request 491, which follows it, merged on 24 December. The lead confirmed on 28 December that these are the two, so the pilot has landed.
  - **D3, against this review's recommendation:** `dw_publish()` is inside the 1.0 promise, not experimental, and 1.0 waits for the publisher mode (#604). The lead had made publishing a third session mode the same day, and the modes are part of the promise. 1.0 does not wait for live submission (#15): added later, it turns a refusal into a working call, which breaks nothing.
  - **D6:** the second consumer is a separate repository. On 31 December the lead chose it: a separate research repository, in R, which is private. The two candidates that ch. Versioning named do not fit. The gate stays open until the chosen repository runs on v0.25.1 or later without local edits (in v0.25.0 `dw_use()` needs `dw_review.R`, which it does not have; #737).
  - **D7:** the Stata field check runs after v0.21.0, which changes Stata commands. On 30 December it moved to after v0.23.0; since 31 December it can run. Who runs it, when, and which commands it covers are still open.
  - **D8:** new projects get one folder per language; the flat layout stays supported (#454).
  - **D10:** the rest of #462 can land in any 1.x release. `run_plan.yml` and the register schema are outside the promise until a second repository uses them.
  - **D11:** the quiet cycle is four weeks from v0.21.0, in DW-Production and the second consumer. A release with a migration note restarts it. v0.22.0 to v0.25.0 each have one, so it starts at v0.25.0.
- **Three rules were added the same day.**
  - v0.21.0 is one release, and DW-Production tries a release candidate before the tag, so that consumers migrate once.
  - A patch release carries fixes only. v0.19.2 stays the one exception.
  - A new optional field in a record is a MINOR change: readers ignore a field they do not know and never require a new one. This joins "What 1.0 covers" (step 5).
- **The scope of the promise is written** (step 5, 31 December), in ch. Versioning, "What 1.0 promises", with a summary in the README. The lead took five more decisions with it:
  - the default edition of reference data (the region release, the UN's population) may move in a minor release, with a "Before you update" note;
  - `dw_run()`, `dw_run_scope()`, `dw_run_indicators()` and the two register functions stay outside the promise, with the files they read (D10), until a second repository uses them;
  - a fix that can change a figure may ship in a patch, and `NEWS.md` says which figures and why;
  - a function or an argument that is to go is kept, with a warning, until the next major version;
  - a newer minimum version of Python or Stata may come in a minor release, with a note.

| Step | State |
|---|---|
| 0. Fix now | Done except what waits for decisions. Merged in #484: the handbook rows, the pull request numbers in `NEWS.md`, and `stata/field_check/README.md`. Merged in #488: cases for the three **none** cells, the rule that fails on one, `r/R/dw_run.R:185`, and the rows on ch. Parity :203 and ch. Versioning :167. Done after D2 and D6 were taken on 28 December: ch. Versioning :152 to :169, ch. Vendoring :224 and the README's `v1.0.0` row. #447 was renumbered and rewritten on 21 December. |
| 1. v0.17.0 | Released on 21 December (#492, #494). Not done, and free to follow the tag since they change no code: the rows on Intro :19 to :23, ch. Running and ch. Register (what v0.17.0 ships), ch. New repository :101, the Glossary entries and "Domain", App. C, ch. Versioning :133 and `coverage.json`. |
| 2. The gates that need people | Decided on 28 December (above). The pilot has landed (D2). The second repository is chosen (D6, 31 December). Waiting: its move to v0.25.1, and a person and a date for the Stata field check (D7). |
| 3. v0.20.0 (was v0.18.0, then v0.19.0), then v0.21.0 | Done. v0.20.0 was released on 28 December, and v0.21.0, with steps 3b and 3f, on 29 December. 3e is done: `dw_compare()`'s keys (#455) shipped in v0.18.0 (#498), with its rows on ch. IO, ch. Running and App. C. Its row on ch. New repository :412 needs no change: the example compares on the columns it saves with. Decided on 22 December: 3a (D4, remove), 3b (#307, convert old caches on first read; Stata leaves the `.json` and `.txt` caches to R and Python for now) and 3d (D9). 3d is done (#320, 25 December), with its rows on ch. IO, ch. Running and App. C; the row on ch. IO "Key columns" needs no change, since key folding was not unified with Stata. 3a is done (#363, 25 December), with the rows of its "If the names are removed" table, except that ch. Aggregation keeps a short "Old names" section, without its badge, as a migration note for code that still calls them. 3c is done: #512 merged in #514 (22 December) and shipped in v0.19.0, with `idvars(..., missok)` still accepted and changing nothing, as the lead chose; its rows on ch. IO :87 and :277 to :286 and on App. C are done with it. The Stata 17 run recorded in #512 settles section 6's open point on what `isid, missok` accepts: it gave the same result as `dw_isid` in every case run, one missing key accepted and two refused. 3f (#261) was decided on 23 December. On 28 December the lead moved 3b and 3f to v0.21.0, which shipped both the next day. |
| 4. The quiet cycle | Decided on 28 December (D11): four weeks, which start at v0.25.0 (31 December), and in the second repository on the day it moves to that version. |
| 5. v1.0.0 | The scope is written (31 December). The rest, the wording that changes with the tag, waits for the other gates. |
