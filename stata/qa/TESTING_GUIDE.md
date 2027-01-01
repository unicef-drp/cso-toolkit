# Testing guide: the Stata suites

How the Stata suites run, how a result is decided, and the rules that keep the
record honest. For the tests of the three languages together, see the handbook
chapter [How the tests are organised](../../book/chapters/testing.qmd).

## Run it

From the repository root:

```stata
do stata/qa/run_tests.do              // every suite; appends test_history.txt
do stata/qa/run_tests.do dw_review    // one suite; the history is not touched
do stata/qa/run_tests.do ERR          // the suites that hold checks of one family
do stata/qa/run_tests.do LIST         // the suites, what each asks, its checks
```

A suite's name is its file name without `test_` and `.do`. A name that is
neither a suite nor a family in use stops the run with return code 198; it
never means "run them all".

Each suite runs in a batch Stata of its own: the one `global cso_qa_stata`
names, else the one the environment variable `STATA_EXE` names, else the Stata
that runs the runner (on macOS, the console Stata inside its application, such
as `StataMP.app/Contents/MacOS/stata-mp`). A path that does not exist stops
the run with return code 601.

To follow one suite line by line while you write it, run it on its own in a
new Stata: `do stata/tests/test_dw_review.do`.

## The suites

Every `stata/tests/test_*.do` is a suite: one per area of the commands. The
runner lists the folder, which is also what `sh tools/certify` does, so a new
suite is in both from the moment its file exists.

`LIST` prints each suite with what it asks (the first line of its file), its
checks by family, and the number of `assert` statements in its source.

A suite:

- runs from the repository root, offline, in temporary folders of its own;
- starts with `clear all` and puts `stata/src/` first on the adopath, so it
  tests this checkout and not a copy installed on the computer;
- stops at its first failed `assert`;
- ends with the line `global cert_suite_done 1`.

## The checks and their families

A suite is a list of checks. Each check begins with a comment line that names
it and says what it asks:

```stata
* ERR-01. duplicated ids: r(459), the envelope, no file and no sidecar
```

The name is `FAMILY-NN`. The family says what kind of question the check
asks. The families are those of the author's other Stata packages, so a
reader who knows one suite can read another:

| Family | A check belongs here when it asks |
|---|---|
| `ENV` | is the environment the commands need there: the adopath, version stamps, the shell, the hasher, the clock, git, a drive mapping |
| `SMOKE` | does the command run at all on the simplest input |
| `DET` | does a pinned input give the pinned result, offline: the files written, the counts, the returned values, where a file goes by mode |
| `REGR` | does the output still match a stored baseline (a golden file, an `expected.csv`) |
| `ERR` | is a wrong input or a forbidden action refused, with the right return code and message |
| `EDGE` | boundary inputs: no rows, one row, missing keys, special characters, very long paths |
| `DATA` | the structure of data read or written: types, keys, duplicates |
| `TRANS` | transformations: aggregation, time windows, weights, derived values |
| `META` | records about data: provenance records, manifests, review files, reports, profiles |
| `DISC` | listing and inventory: what exists, what is cached |
| `SYNC` | bringing files from a release into a project: pull, sync, update |
| `INT` | work with something outside the command: git, a child Stata, the shell, Python |
| `DOC` | documentation as tests: the examples of the help files and the use cases run |
| `XPLAT` | does Stata agree with R and Python: shared options tables, fixtures and expected results |
| `EXT`, `PERF` | very large inputs; time or memory against a stated limit. No check yet. |

Rules for a name:

- **Numbers run from 01 for each family inside a suite**, in the order of the
  file. A check's full name is `<suite>/<FAMILY-NN>`: `dw_save_contract/ERR-01`.
- **A part of a check takes a letter**: `ERR-03a`, `ERR-03b`.
- **One name per question, not per `assert`.** A loop over a table of cases is
  one check.
- **A check that mixes two families takes the one that says what is wrong
  when it fails.** A refusal is `ERR` even when the check also looks for a
  file that must not exist.
- **A check written for a fixed bug** is named by what it asks, and the line
  under its name is the tag the three languages share, `* REG-<issue>`
  (handbook, [How the tests are organised](../../book/chapters/testing.qmd)):

  ```stata
  * ERR-04. a write that arrived through git is not concurrent
  * REG-178
  ```

  A search for `REG-178` then finds the guard in R, Python and Stata. `REG` is
  that tag, not a family: it takes no full stop and is not counted.
- **A name is never reused.** When a check is removed, its name goes into the
  table below, and the next check of that family takes the next number.
- The line is a comment at the start of a line, outside `mata:` and `python:`
  blocks (inside them a line that starts with `*` is code).

`sh tools/check` and CI apply these rules without Stata (`tools/stata_qa.py`).
The runner reads the names before anything runs. A suite with no name, with a
name used twice, with a family that is not in the table, with the numbers of a
family not running from 01 in the order of the file (a number may be skipped
only when its name is in the table of retired names below), or with a name
that table lists, stops the run with return code 198, as does a suite whose
last line of code is not `global cert_suite_done 1`. A line that looks like a
name but is not one (`* ERR-3.`, `*ERR-03.`, `* err-03.`) is said as a warning,
and is not counted. When a suite fails, the runner reports the last name its
log reached: `FAILED -- return code 9 at ERR-03`.

### Retired names

| Suite | Name | Removed | Why |
|---|---|---|---|
| (none yet) | | | |

## How a result is decided

For each suite the runner writes a small wrapper do-file and starts a batch
Stata on it. The wrapper runs the suite under `capture` and then writes
`logs/test_<suite>.result`:

```
rc 0 done 1
```

`rc` is the suite's return code. `done` is 1 when the suite's last line ran.

| Result file | Verdict |
|---|---|
| `rc 0 done 1` | passed |
| `rc` not 0 | failed: an `assert` or a command stopped the suite |
| `rc 0`, `done` not 1 | not completed: the suite left before its last line |
| no file | no result: Stata stopped before the wrapper finished |

Only "passed" is green. The run is `GATE GREEN` when every suite passed, and
`GATE RED` otherwise.

## Five rules that keep the record honest

**1. The verdict comes from a file only execution can write.** A Stata log
echoes every line it reads, so the word "PASS" reaches it from a comment, or
from a branch that did not run. The log is for reading; it is never searched
for a verdict.

**2. Return code 0 is not enough.** A plain `exit` part way through a suite
also returns 0. The suite's last line sets `cert_suite_done`, and a suite that
did not reach it is not completed. `sh tools/check` stops when a suite's last
line of code is anything else.

**3. No result is a failure, never a skip.** A Stata that was killed, hung or
closed leaves no result file. That run is recorded red.

**4. What the run before left is erased first.** The result and the log of a
suite are deleted before the suite starts, so an old file cannot be read as
this run's.

**5. Each suite has a Stata of its own.** The globals, programs and adopath
one suite leaves behind cannot reach the next, and the order of the suites
cannot change a result.

These are the rules of the parity certificate (`conformance/certify.py`), so
the two give the same verdict for a suite.

## The history file

A full run appends one stanza to `test_history.txt`:

```
==============================================================================
Test Run:  26 Dec 2026
Started:   21:49:38
Ended:     21:53:42
Duration:  4m 4s
Branch:    feat/stata-qa-protocol
Commit:    a8a43e9aac568df14a1890d410688d29a9e18255
Dirty:     no
Version:   0.19.4
Stata:     17 MP (Windows)
Suites:    24 run, 24 green, 0 red
Checks:    245 of 245
Families:  ENV 4, SMOKE 1, DET 61, REGR 1, ERR 69, EDGE 19, DATA 6, TRANS 6, META 23, DISC 2, SYNC 9, INT 5, DOC 38, XPLAT 1
Asserts:   1005
  - collab_guards              passed      14 checks   87 asserts    27s
  - config_user_block          passed      9 checks    20 asserts    4s
  ...
Result:    GATE GREEN
Logs:      stata/qa/logs/test_<suite>.log
==============================================================================
```

- **It is appended, never edited.** A red run is recorded like a green one.
  Tests and their results are kept, not thrown away (Gould 2001).
- **A run of one suite appends nothing.** It is not a record of the suites.
- **`Commit` and `Dirty` say what was tested.** `Dirty: yes` means a tracked
  file differed from the commit, or a file git neither tracks nor ignores was
  there (a new suite, say: the runner runs every `test_*.do` on disk), so the
  stanza is not evidence about the commit. The history file itself is left
  out of that question.
- **`Stata` is the Stata that ran the suites.** When `cso_qa_stata` or
  `STATA_EXE` names another one, the line gives its file name and the
  setting, then the Stata that ran the runner.
- **`Checks` counts the named checks** of the suites that passed, out of all
  that exist, and `Families` gives all of them by family. A total that falls
  between two runs means checks were removed: the table of retired names must
  account for each.
- **`Asserts` counts `assert` statements in the source** of the suites that
  passed. It is the size of what ran, not a count of checks that passed one
  by one: a suite stops at its first failure, so a suite that passed ran to
  its end. A number that falls between two runs means assertions were removed.
- **Commit the stanza** in the pull request of the change it tested, after
  that change is committed: a run of work not yet committed says `Dirty: yes`.

## What the runner does not do

- **No time limit.** A suite that hangs holds the run. `sh tools/certify`
  stops a suite after 15 minutes; use it when a suite may hang.
- **No installation over the network.** The suites test `stata/src/` in this
  checkout, and `test_net_install.do` installs the packages from its folder.
  The published release is installed by hand (see `test_protocol.md`).
- **A suite cannot run one check alone.** A suite is a sequence in which a
  later check may use what an earlier one made, so the smallest unit the
  runner runs is a suite. A failure names the suite, its return code and the
  last check its log reached; the suite's log shows the line.

## Adding a suite

1. Create `stata/tests/test_<area>.do`. Its first line says what it asks:
   `*! test_<area>.do -- <what the suite checks>.`
2. Follow the rules in [stata/tests/README.md](../tests/README.md): run from
   the repository root, stop on a failed `assert`, end with
   `global cert_suite_done 1`.
3. Name every check: `* FAMILY-NN. what it asks` (see the table above).
4. For a fixed bug, add the tag `* REG-<issue>` under the check's name and see
   the check fail on the code before the fix. A regression test that never
   failed proves nothing.
5. Run it alone (`do stata/qa/run_tests.do <area>`), then run everything.
6. `stata/tests/` is part of the parity certificate's content, so record a
   new certificate: `sh tools/certify --record`.

## References

- Gould, W. (2001). Statistical software certification. *The Stata Journal*,
  1(1), 29–50.
