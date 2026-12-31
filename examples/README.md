# Worked examples

Nine everyday tasks, each done from start to finish with the toolkit. Each
folder holds the same script in R (`r.R`), Python (`python.py`) and, for
A, C, E, H and I, Stata (`stata.do`), and `expected.csv`: what every version must
find, one `step` and `value` per row.

| Folder | Task | Languages |
|---|---|---|
| `a-produce-an-indicator` | Read, check, join, save with provenance, compare with the previous vintage | R, Python, Stata |
| `b-regional-aggregates` | Time window, population weights, regional and world means, footnote | R, Python |
| `c-review-a-run` | A reviewer reruns a deposited step and compares inputs and values | R, Python, Stata |
| `d-start-a-project` | Scaffold a project, add a sector script, audit the scripts | R, Python |
| `e-several-producers` | Switch to several producers; the write guard and a takeover | R, Python, Stata |
| `f-keep-the-toolkit-current` | Check, preview and apply an update of the vendored toolkit | R, Python |
| `g-describe-and-publish` | Reports, the API cache list, the allowlist, a dry-run publication | R, Python |
| `h-download-source-files` | Download the files a source publishes, checked and recorded; a corrected file; a reviewer's check | R, Python, Stata |
| `i-keep-files-in-the-repository` | Keep the original of each file in the repository, bring the copies in step, commit the records | R, Python, Stata |

Every script runs offline: it works in a temporary folder and reads small
made-up files from `conformance/fixtures/`. Run them from the repository
root, with the package installed:

```sh
Rscript examples/a-produce-an-indicator/r.R
python examples/a-produce-an-indicator/python.py
```

and in Stata, from the same folder, `do examples/a-produce-an-indicator/stata.do`.
`i-keep-files-in-the-repository` also needs git, and
`f-keep-the-toolkit-current` git and the release tags (`git fetch --tags`).

The test suites run every script and compare its results with
`expected.csv` (`python/tests/test_use_cases.py`,
`r/tests/testthat/test-use_cases.R`, `stata/tests/test_use_cases.do`). The
handbook chapter "Worked examples" shows the scripts side by side; its code
blocks are generated from these files by `sh tools/docs-tables`.
