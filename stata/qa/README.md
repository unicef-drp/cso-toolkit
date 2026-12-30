# stata/qa: the QA of the Stata commands

One entry point runs every Stata suite and keeps a record of each full run.

## Quick reference

From the repository root:

```stata
do stata/qa/run_tests.do              // every suite; appends test_history.txt
do stata/qa/run_tests.do dw_review    // one suite; the history is not touched
do stata/qa/run_tests.do ERR          // the suites that hold checks of one family
do stata/qa/run_tests.do LIST         // the suites, what each asks, its checks
```

In batch:

```
"C:\Program Files\Stata17\StataMP-64.exe" /e do stata/qa/run_tests.do     (Windows)
stata-mp -b do stata/qa/run_tests.do                                       (elsewhere)
```

The run ends with `GATE GREEN` or `GATE RED`, and with return code 9 when it
is red. A full run takes about five minutes.

## What is here

| File | What it is |
|---|---|
| `run_tests.do` | The runner. It runs every `stata/tests/test_*.do`, each in a batch Stata of its own. |
| `test_history.txt` | The record: one stanza per full run, appended and never rewritten. Committed. |
| `TESTING_GUIDE.md` | The families of checks and how a check is named, how the runner decides, the rules that keep the record honest, how to add a suite. |
| `test_protocol.md` | What to run and check before a change is merged and before a release. |
| `logs/` | One log and one result file per suite, from the last run. Not committed. |

The suites themselves are in [`stata/tests/`](../tests/). The runner finds
them by listing that folder, so `LIST` is always the full set; no table here
repeats it.

## How this fits with the parity certificate

| | `stata/qa/run_tests.do` | `sh tools/certify --record` |
|---|---|---|
| Runs | the Stata suites | the parity cases in R, Python and Stata, and the Stata suites |
| Needs | Stata | Stata, R and Python |
| Decides by | the result file a wrapper writes after each suite | the same |
| Records | `stata/qa/test_history.txt`, by date and commit | `.parity/<hash>.json`, by the content of the source |
| Is the gate of | a change to the Stata commands, and a release | a release |
| Checked without Stata by | `python tools/stata_qa.py --verify` | `sh tools/certify --verify` |

The two give the same verdict for a suite, because the runner here follows the
certificate's rules. A release needs both: CI fails a pull request into `main`
without a green, clean, full run of exactly its Stata code and version. The
version must be higher than the one on `main` when the toolkit's code has changed.

## Settings

The runner starts the same Stata that runs it. To start another one:

```stata
global cso_qa_stata "C:/Program Files/Stata18/StataMP-64.exe"
```

or set the environment variable `STATA_EXE` before starting Stata. The
stanza then names that Stata by its file name.
