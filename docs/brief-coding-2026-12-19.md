# Brief: the coding group, 19 December 2026

For the session that coordinates the library code, and for the agents it starts. The companion brief, for the handbook, is `docs/brief-documentation-2026-12-19.md`.

## Why there are two threads

On 19 December JP split the work between two threads (D22 in `docs/dw-run-plan-2026-12-18.md`, amended):
- **A code PR carries** its help pages, its NEWS entry, the generated tables, and only the handbook edits that keep the book true to the code.
- **A documentation thread writes** the chapters and their sections, in PRs of its own, once the code is in `develop`.

The aim: documentation no longer waits on code, and code PRs are smaller to review.

## What the coding group edits

**Its own files**
- `r/`, `python/`, `stata/`, `conformance/`, `tools/` and `.parity/`;
- `templates/`, except `templates/metadata/README.md`, the README for the owners, which belongs to the documentation thread;
- the coverage notes in `book/_data/coverage.json`;
- the function lists in `README.md`;
- NEWS entries under "Added", "Changed" and "Fixed".

**Generated files: run the generator, never edit by hand**

| File | Generator |
|---|---|
| `r/man/` and `NAMESPACE` | roxygen2 |
| `conformance/fixtures/expected/api_surface.json` and the fixture manifests | `python tools/api_surface.py --write` |
| `book/_generated/` | `sh tools/docs-tables` |
| the template copies in the packages | `python tools/sync_templates.py` |

**In the handbook: only edits that keep the book true to the code.** That means a renamed argument, a changed default, a removed function, or an example that would no longer run. New chapters and sections belong to the documentation thread.

## What every code PR carries

This list is §5 of the plan, without the handbook drafting.
- **Tests:** tests for the change, and the full suite of each language it touches. For a new rule, add a mutation that the tests catch.
- **Help pages:**
  - roxygen comments, with `r/man/` regenerated;
  - docstrings in Python;
  - `.sthlp` files and the `.pkg` list in Stata.
- **Bookkeeping:**
  - a row in `r/R/README.md` ("What each file needs") for each new R file;
  - `python tools/api_surface.py --write` for a changed public signature or default;
  - a parity case, or a registered gap, for each new function in the other two languages;
  - `sh tools/docs-tables`;
  - a NEWS entry.
- **Certificate:** `sh tools/certify --record`, committed last. Then `sh tools/check` must pass.
- **Docs impact:** a paragraph in the PR description that names each chapter and section the change affects, and what in each is now out of date. The documentation thread works from it.

## How the work is done

**Agents**
- The coordinating session plans the work, starts agents and checks what they do.
- At most three agents run at once, each in a worktree and branch of its own, with local commits only.
- The coordinator verifies every agent's claim before anything is pushed: the tests, a mutation or two, the help pages against roxygen's output, `sh tools/check`, and the certificate.

**JP's word**
- Nothing is pushed, no PR is opened and nothing is merged without JP's word.
- Stacked PRs merge in order, with a merge commit, and the next PR is then retargeted to `develop`.
- Branches are deleted only on JP's word.
- The R, Python and conformance checks run only on PRs into `develop` or `main`, and changing a PR's base starts no run. To run them, close and reopen the PR, on JP's word.

**The laptop**
- One certify run at a time: it takes 20 to 30 minutes and starts Stata.
- Check that none is running before you start one; a run can outlive the session that started it.

**The repository is public.** The same rules hold as in the documentation brief:
- counts and generic names only;
- DW-Production's leads by team handle;
- write "DW-Production issue 447", never "#447".

## The queue, in order

1. **#465 (PR 2, `dw_run()`).**
   - It targets `develop`. Its full checks ran on 19 December, and all passed except `coverage`: covr rewrites the branches of `dw_run()`'s `if` default for `on_error`, so the API-surface lock read covr's code and failed.
   - The fix, 8bded0f, skips that lock under covr only; the lock still runs in every R CMD check job. It is merged into #466's branch too. Both wait for JP's word to push.
   - On JP's word: merge it, retarget #466 to `develop`, update #466's first line, and run #466's checks.
2. **#466 (PR 3, the register).** Merge it on JP's word.
3. **Two Python bugs in `python/src/dw_api.py`**, found in the 18 December handbook review and confirmed by reading the code at `develop` (not yet run):
   - `_fetch_ilo` always passes `version = "1.0"`, and `_fetch_sdmx` warns whenever a version comes with a flow reference that has no commas. So every ILO call with the usual short flow reference warns.
   - When a fetcher raises `TypeError` or `KeyError`, `dw_api_fetch` raises a `RuntimeError` that prints the fetch arguments as passed. The sidecar gets them redacted (`_redact_sensitive`).

   For each bug:
   - reproduce it on `develop`;
   - check whether R and Stata behave the same;
   - file an issue on JP's word;
   - fix it, with a regression test (`REG-<issue>`).
4. **PR 4: `dw_indicator_seed()`** (plan §3.3, D19), after #466.
5. **PR 5: `action = "check"`** (plan §3.11), after PR 4.
6. **After the DW-Production pilot:** Python and Stata ports of `dw_log_output()`, `dw_log_compare()` and `dw_run()`. Until then they stay registered gaps.
7. **When JP cuts a release:** tell DW-Production's session the tag. It vendors releases only.

## Working alongside the documentation thread

- **It owns the chapters.** Ask before rewriting a section; JP decides when the two threads disagree.
- **Shared files:**
  - when NEWS conflicts, keep both entries;
  - when a generated file conflicts, run its generator again.
- **When a code change makes a chapter wrong:** make the smallest fix in the code PR, and name it under "Docs impact". The documentation thread rewrites around it.
