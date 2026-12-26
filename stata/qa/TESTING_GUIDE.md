# Testing guide: the Stata suites

How the Stata suites run, how a result is decided, and the rules that keep the
record honest. For the tests of the three languages together, see the handbook
chapter [How the tests are organised](../../book/chapters/testing.qmd).

## Run it

From the repository root:

```stata
do stata/qa/run_tests.do              // every suite; appends test_history.txt
do stata/qa/run_tests.do dw_review    // one suite; the history is not touched
do stata/qa/run_tests.do LIST         // the suites and what each asks
```

A suite's name is its file name without `test_` and `.do`. A name that matches
no suite stops the run with return code 198; it never means "run them all".

To follow one suite line by line while you write it, run it on its own in a
new Stata: `do stata/tests/test_dw_review.do`.

## The suites

Every `stata/tests/test_*.do` is a suite: one per area of the commands. The
runner lists the folder, which is also what `sh tools/certify` does, so a new
suite is in both from the moment its file exists.

`LIST` prints each suite with what it asks (the first line of its file) and
the number of `assert` statements in its source.

A suite:

- runs from the repository root, offline, in temporary folders of its own;
- starts with `clear all` and puts `stata/src/` first on the adopath, so it
  tests this checkout and not a copy installed on the computer;
- stops at its first failed `assert`;
- ends with the line `global cert_suite_done 1`.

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
Started:   21:10:48
Ended:     21:15:47
Duration:  4m 59s
Branch:    feat/stata-qa-protocol
Commit:    ef1409707ef0f0e6d71f5735c64934d03e3ac0c2
Dirty:     no
Version:   0.19.4
Stata:     17 MP (Windows)
Suites:    24 run, 24 green, 0 red
Asserts:   1005
  - collab_guards              passed         87 asserts      34s
  - config_user_block          passed         20 asserts       4s
  ...
Result:    GATE GREEN
Logs:      stata/qa/logs/test_<suite>.log
==============================================================================
```

- **It is appended, never edited.** A red run is recorded like a green one.
  Tests and their results are kept, not thrown away (Gould 2001).
- **A run of one suite appends nothing.** It is not a record of the suites.
- **`Commit` and `Dirty` say what was tested.** `Dirty: yes` means a tracked
  file differed from the commit, so the stanza is not evidence about the
  commit. The history file itself is left out of that question.
- **`Asserts` counts `assert` statements in the source** of the suites that
  passed. It is the size of what ran, not a count of checks that passed one
  by one: a suite stops at its first failure, so a suite that passed ran to
  its end. A number that falls between two runs means assertions were removed.
- **Commit the stanza** with the change it tested.

## What the runner does not do

- **No time limit.** A suite that hangs holds the run. `sh tools/certify`
  stops a suite after 15 minutes; use it when a suite may hang.
- **No test of an installed copy.** The suites test `stata/src/` in this
  checkout. `net install` from a release is not tested here.
- **One identifier per suite, not per check.** A failure names the suite and
  its return code; the suite's log shows the line.

## Adding a suite

1. Create `stata/tests/test_<area>.do`. Its first line says what it asks:
   `*! test_<area>.do -- <what the suite checks>.`
2. Follow the rules in [stata/tests/README.md](../tests/README.md): run from
   the repository root, stop on a failed `assert`, end with
   `global cert_suite_done 1`.
3. For a fixed bug, name the check `REG-<issue>` and see it fail on the code
   before the fix. A regression test that never failed proves nothing.
4. Run it alone (`do stata/qa/run_tests.do <area>`), then run everything.
5. `stata/tests/` is part of the parity certificate's content, so record a
   new certificate: `sh tools/certify --record`.

## References

- Gould, W. (2001). Statistical software certification. *The Stata Journal*,
  1(1), 29–50.
