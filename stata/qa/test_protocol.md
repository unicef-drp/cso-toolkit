# Test protocol: the Stata commands

What to run and check before a change to the Stata commands is merged, and
before a release. The steps are short on purpose: each one names a command
and what its result must be.

## Purpose

The Stata commands in `stata/src/` must do what the R and Python functions do,
and must keep doing it. Three things show that:

| Layer | Asks | Run with |
|---|---|---|
| The Stata suites | does each command behave as documented | `do stata/qa/run_tests.do` |
| The parity cases | do R, Python and Stata give the same result | `sh tools/certify` |
| The repository checks | are versions, names, case files and generated pages in step | `sh tools/check` |

## Before you start

- Stata 16 or later. The suites run offline.
- Run from the repository root, on a checkout with no change in tracked
  files, so that the record names a commit.
- For the parity cases: R and Python as well (see the handbook chapter
  [How the three languages stay in step](../../book/chapters/parity.qmd)).

## A change to a Stata command

1. Write or change the test first, in the suite of that area
   (`stata/tests/test_<area>.do`). A new check gets a name, `FAMILY-NN`, by
   the kind of question it asks ([TESTING_GUIDE.md](TESTING_GUIDE.md)).
2. For a fixed bug, see the new check fail on the code before the fix.
3. Run the suite: `do stata/qa/run_tests.do <area>`.
4. Run every suite: `do stata/qa/run_tests.do`. The result must be
   `GATE GREEN`.
5. Commit the new stanza of `stata/qa/test_history.txt` in the same pull
   request, after the change: run step 4 on the committed change, so that
   the stanza says `Dirty: no`.
6. If the command exists in R and Python, change them in the same pull
   request, or register the gap in the parity case with its issue and reason.
7. Record the parity certificate: `sh tools/certify --record`.
8. Run `sh tools/check`.

## Checklist for a pull request

- [ ] The suite of the area has a check for the change, named `FAMILY-NN`.
- [ ] No name of a check was reused or changed; a removed check is in the table of retired names.
- [ ] `do stata/qa/run_tests.do` ends with `GATE GREEN`, and the stanza is committed.
- [ ] The stanza says `Dirty: no`.
- [ ] The help file (`.sthlp`) says what the command now does, and its examples run (`test_examples`).
- [ ] `sh tools/certify --verify` passes for the head commit.
- [ ] `sh tools/check` passes.
- [ ] `NEWS.md` has the entry.

## Checklist for a release

- [ ] The last stanza of `stata/qa/test_history.txt` is `GATE GREEN`, with the release's `Version` and `Dirty: no`.
- [ ] No suite is missing from that stanza: its `Suites` line counts every `stata/tests/test_*.do`.
- [ ] `python tools/stata_qa.py --verify` passes for the release commit. It checks the two lines above, and that the run was of exactly this Stata code.
- [ ] `sh tools/certify --verify` passes for the release commit. CI enforces this and the line above on a pull request into `main`.
- [ ] `python tools/release_report.py --verify` passes: the test report in the handbook is the report of these two records.
- [ ] The version stamps agree (`sh tools/check`): the three `.pkg` files and `install_cso_toolkit.do` in `stata/`, `dw_toolkit_version.ado` and the rest.
- [ ] By hand, once the release is published: run `install_cso_toolkit.do` from the release tag, run `dw_toolkit_version`, and open one help file. `test_net_install.do` installs them from the folder, not over the network.

## Success criteria

- Every suite passes. One red suite stops the merge; there is no "known
  failure".
- A suite that did not complete, or left no result, counts as red.
- A suite is never removed or emptied to turn a run green. A check that is no
  longer right is changed in the same pull request as the behaviour, and the
  pull request says so.

## What is recorded, and where

| Record | Where | Committed |
|---|---|---|
| One stanza per full run of the Stata suites | `stata/qa/test_history.txt` | yes |
| The log and result of each suite, last run | `stata/qa/logs/` | no |
| The parity certificate | `.parity/<hash>.json` | yes |

How the runner decides and what a stanza holds:
[TESTING_GUIDE.md](TESTING_GUIDE.md).
