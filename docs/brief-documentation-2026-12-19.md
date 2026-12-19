# Brief: the documentation thread, 19 December 2026

For the session that writes and maintains the handbook (`book/`), and for whoever reviews its work. The companion brief, for the code, is `docs/brief-coding-2026-12-19.md`.

## Why there are two threads

On 19 December JP split the work between two threads (D22 in `docs/dw-run-plan-2026-12-18.md`, amended):
- **A code PR carries** its help pages, its NEWS entry, the generated tables, and only the handbook edits that keep the book true to the code.
- **This thread writes** the chapters and their sections, in PRs of its own, once the code they describe is in `develop`.

The aim: documentation no longer waits on code, and code PRs are smaller to review.

## What this thread edits, and what it leaves alone

| This thread | The coding group | Nobody, by hand |
|---|---|---|
| everything under `book/` except the two entries in the next column: chapters, appendices, front matter, `introduction.qmd`, `index.qmd`, `includes/`, `images/`, `_quarto.yml`, and the table generator `_scripts/gen_tables.py` | `r/`, `python/`, `stata/`, `conformance/`, `tools/`, and `templates/` except the file in this thread's column | `book/_generated/`: run `sh tools/docs-tables` |
| `templates/metadata/README.md`, the README written for database managers and unit chiefs. PR 3 (#466) adds it. It is not copied into the packages (`SHIPPED` in `tools/sync_templates.py`) | the coverage notes in `book/_data/coverage.json`, one for each new function | `docs/handbook/`: rebuilt by the publish workflow |
| the prose of `README.md`, and the hand-written notes in `docs/` | the function lists in `README.md`, which `tools/check_names.py` tests | `.parity/`: written by `sh tools/certify --record` |
| `NEWS.md`: entries under "Documentation" | `NEWS.md`: entries under "Added", "Changed" and "Fixed" | |

What follows from that split:
- **No certificate.** The parity certificate hashes only the code paths: `r/R`, `python/src`, `stata/src`, `stata/tests` and `conformance/` (`CERT_PATHS` in `conformance/certify.py`).
  - A PR that edits only this thread's files keeps the current certificate, so this thread never runs `sh tools/certify`.
  - Templates other than the owners' README are code. The toolkit reads them, and the ones it ships are copied into `python/src/templates/`, a certified path.
- **A code bug found while writing belongs to the coding group.**
  - File an issue, or name the bug in the PR description. Do not fix code here.
  - Until the fix merges, keep the prose matching what the code does, and point to the issue.

## How a PR is made

**Branch and review**
- Work in a worktree and branch of your own, off `develop`, and open the PR into `develop`. JP reviews and merges.
- Make atomic commits. Push nothing, and open no PR, without JP's word.

**Before asking for review**
- Each changed chapter must render with no warnings: `cd book && quarto render chapters/<file>.qmd --to html`.
  - Rendering rewrites `book/.gitignore`; put it back with `git restore book/.gitignore`.
  - CI renders the whole book on every PR that touches `book/`: that is the `build` check.
- `sh tools/check` must pass. It checks the handbook tables (`book/_scripts/gen_tables.py --check`), the public names and the certificate.

**House rules**
- Each fact has one home; other chapters point to it.
- No language coverage in prose: the generated badges and tables show it.
- Chapters are referred to by title, not by number.
- Keep `aliases:` when a page moves.
- Terms: project profile (`profile_<repo>.R`), project conductor (`run_<repo>.R`), sector conductor (`00_run_<code>.R`) and step scripts. Never "runner" for a script.

**The repository is public**
- Counts and generic names only: no data paths, and no per-sector row counts, from DW-Production.
- Name DW-Production's leads by team handle, not by name.
- Here "#447" links to this repository's own issue 447 ("Road to 1.0"). For DW-Production's issue, write "DW-Production issue 447".

**After a merge into `develop`**
- The "Handbook (Quarto book)" workflow rebuilds `docs/handbook/` through a bot PR, "chore(handbook): rebuild docs/handbook", which merges itself.
- If that bot PR stays open, the step failed: read its run log.
- Quarto's setup sometimes fails with "Unable to determine latest release for rstudio/tinytex-releases ... 403 - Forbidden". That is GitHub's rate limit, not the change: rerun the failed job once (`gh run rerun <id> --failed`).

## The queue, in order

1. **#463, "correct stale Stata claims"** (open, awaiting JP's review).
   - Its `build` check failed on 18 December on the rate limit above, not on the change; rerun it.
   - #461 and #464 have merged since. Bring the branch up to date by merging `develop` into it, and take over any review fixes.
2. **The two new chapters, read against the code.**
   - "Running the pipeline with `dw_run()`" (#465) and "The indicator register" (#466) were drafted with the code.
   - After each merges, read it against `r/R/dw_run.R`, `r/R/dw_log.R` and `r/R/dw_indicator_register.R` at `develop`, and fix any drift in a PR of this thread.
3. **The rest of the 18 December handbook review**, one PR per Part, each on JP's go-ahead, in this order:
   - Part II: the compare, provenance and Stata examples; the sentence on credentials in "The external-API contract", which still says R stores them as passed (R has redacted them since 5 December); the IO chapter's order;
   - Part III;
   - Part I, with the front matter;
   - Parts V and VI;
   - Part IV;
   - last, the book's order, and references by title.

   JP still has to decide four things: the book's order; the wording of the AI disclosure; datalib's tier, and whether Part V documents its API again; the vendoring default (update or sync). The findings are in JP's working notes, not in this repository: ask him for them.
4. **The RStudio screenshot of the project conductor**, for "Wiring the run". It needs JP at his desktop.
5. **After PR 4 (`dw_indicator_seed()`) and PR 5 (`check`) merge:**
   - in "The indicator register", the sections "Prefilling the register" and "Checking the register";
   - in `templates/metadata/README.md`, the matching parts.
6. **Standing work:** after each code PR merges, read its "Docs impact" paragraph and bring the chapters in line, in a PR of this thread.

## Working alongside the coding group

- **Merges to watch:** `gh pr list --base develop --state merged --limit 10`.
- **Shared files:**
  - when NEWS conflicts, keep both entries;
  - when a generated file conflicts, run its generator again (`sh tools/docs-tables`); never resolve it by hand.
- **The laptop:** full test suites and certify runs belong to the coding group. Render single chapters here; CI renders the whole book.
- **DW-Production has its own session.** Its handbook pages are written there, not here. They include chapter 103 on the conductors and the owners' page "Keeping your sector's register".
