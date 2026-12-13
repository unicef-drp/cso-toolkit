"""The use cases in examples/ run and give the agreed results (QA plan, section 7).

Each folder examples/<letter>-<name>/ holds one task done end to end with
the toolkit, in R (r.R), Python (python.py) and, where the functions exist,
Stata (stata.do), and the result every version must give (expected.csv:
two columns, step and value). This file runs each python.py in its own
Python, from the repository root, with CSO_EXAMPLE_RESULT naming the file
to write, and compares what it wrote with expected.csv value by value.

A last test checks that the scripts between them call every public
function, so a function added to the package without a use case is noticed.
Mirrors: r/tests/testthat/test-use_cases.R, stata/tests/test_use_cases.do.
"""
from __future__ import annotations

import csv
import os
import re
import subprocess
import sys
from pathlib import Path

import pytest

import cso_toolkit
from cso_toolkit._deprecation import RENAMED

REPO = Path(__file__).resolve().parents[2]
EXAMPLES = REPO / "examples"
CASES = sorted(p.parent.name for p in EXAMPLES.glob("*/python.py"))


def _rows(path: Path) -> list[tuple[str, str]]:
    with open(path, newline="", encoding="utf-8") as f:
        return [(r["step"], r["value"]) for r in csv.DictReader(f)]


def _has_tag(tag: str) -> bool:
    out = subprocess.run(["git", "-C", str(REPO), "rev-parse", "-q", "--verify", f"refs/tags/{tag}"],
                         capture_output=True, text=True)
    return out.returncode == 0


def test_every_use_case_has_its_expected_result():
    assert CASES, "no use case found under examples/"
    for case in CASES:
        assert (EXAMPLES / case / "expected.csv").is_file(), case
        assert (EXAMPLES / case / "r.R").is_file(), case


@pytest.mark.parametrize("case", CASES)
def test_use_case_gives_the_expected_result(case, tmp_path):
    if case.startswith("f-") and not (_has_tag("v0.14.0") and _has_tag("v0.15.0")):
        pytest.skip("use case F updates a project from v0.14.0 to v0.15.0: needs both git tags")
    result = tmp_path / "result.csv"
    env = dict(os.environ, CSO_EXAMPLE_RESULT=str(result), PYTHONUTF8="1")
    # The scripts import the same cso_toolkit as these tests: an installed
    # package is found anyway; a folder on the path is passed on.
    parent = Path(cso_toolkit.__file__).resolve().parents[1]
    if parent.name != "python" and (parent / "cso_toolkit").is_dir():
        env["PYTHONPATH"] = os.pathsep.join(filter(None, [str(parent), os.environ.get("PYTHONPATH")]))
    run = subprocess.run([sys.executable, str(EXAMPLES / case / "python.py")], cwd=REPO, env=env,
                         capture_output=True, text=True, timeout=600)
    assert run.returncode == 0, f"{case}/python.py failed:\n{run.stdout}\n{run.stderr}"
    assert _rows(result) == _rows(EXAMPLES / case / "expected.csv")


def test_the_use_cases_call_every_public_function():
    used: set[str] = set()
    for script in EXAMPLES.glob("*/python.py"):
        used |= set(re.findall(r"\b[A-Za-z_][A-Za-z0-9_]*\b", script.read_text(encoding="utf-8")))
    # An alias counts as its function: dw_aggregate_data is dw_aggregate_data.
    seen = {id(getattr(cso_toolkit, n)) for n in used if hasattr(cso_toolkit, n)}
    missing = [n for n in cso_toolkit.__all__
               if callable(getattr(cso_toolkit, n)) and n not in RENAMED and n not in used and id(getattr(cso_toolkit, n)) not in seen]
    assert missing == []
