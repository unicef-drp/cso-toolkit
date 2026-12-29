"""Every function the three languages share is called by default in a parity case.

conformance/defaults_check.py reads the drivers and the signatures; these tests
show that it passes on the repository and that it sees each kind of gap.
    python -m pytest conformance/tests
"""
from __future__ import annotations

import copy
import importlib.util
import json
import shutil
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
_spec = importlib.util.spec_from_file_location("defaults_check", ROOT / "conformance" / "defaults_check.py")
check = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(check)
API, SPEC = check.surface(ROOT), check.load(ROOT, "conformance/defaults.json")


@pytest.fixture()
def repo(tmp_path):
    """A copy of what the check reads."""
    for d in ("cases", "drivers"):
        shutil.copytree(ROOT / "conformance" / d, tmp_path / "conformance" / d)
    for f in ("defaults.json", "fixtures/expected/api_surface.json"):
        (tmp_path / "conformance" / f).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(ROOT / "conformance" / f, tmp_path / "conformance" / f)
    return tmp_path


def change(repo, rel, old, new):
    p = repo / "conformance" / rel
    s = p.read_text(encoding="utf-8")
    assert old in s, old
    p.write_text(s.replace(old, new), encoding="utf-8")


def test_the_repository_passes():
    assert check.problems(ROOT) == []


@pytest.mark.parametrize("driver, old, new, lang", [
    ("driver_r.R", 'dw_verify_z(file.path(d, "teams/a.csv"))', 'dw_verify_z(file.path(d, "teams/a.csv"), compare = "size")', "r"),
    ("driver_python.py", 'dw_verify_z(str(d / "teams" / "a.csv"))', 'dw_verify_z(str(d / "teams" / "a.csv"), "size")', "python"),
    ("driver_stata.do", "dw_verify_z \"`d'/teams/a.csv\"\n    local vz", "dw_verify_z \"`d'/teams/a.csv\", comp(size)\n    local vz", "stata"),
])
def test_a_call_that_passes_an_option_is_not_a_default_call(repo, driver, old, new, lang):
    change(repo, f"drivers/{driver}", old, new)
    assert check.problems(repo) == [
        f"dw_verify_z: no call by default in {lang}, case defaults_files: it always passes compare"]


def test_a_function_without_an_entry_and_an_entry_without_a_function(repo):
    p = repo / "conformance" / "defaults.json"
    spec = json.loads(p.read_text(encoding="utf-8"))
    spec["functions"]["dw_gone"] = spec["functions"].pop("dw_root")
    p.write_text(json.dumps(spec), encoding="utf-8")
    errs = check.problems(repo)
    assert [e.split(":")[0] for e in errs] == ["dw_root", "dw_gone"]


def test_a_case_that_leaves_a_language_out(repo):
    p = repo / "conformance" / "cases" / "defaults_analysis.json"
    case = json.loads(p.read_text(encoding="utf-8"))
    case["languages"] = ["r", "python"]
    p.write_text(json.dumps(case), encoding="utf-8")
    assert "dw_merge: case defaults_analysis does not run in stata" in check.problems(repo)


def test_a_default_value_that_differs_between_r_and_python():
    api = copy.deepcopy(API)
    i = api["python"]["dw_verify_z"].index("compare='size'")
    api["python"]["dw_verify_z"][i] = "compare='sha256'"
    assert check.signature_problems(API, SPEC) == []
    assert check.signature_problems(api, SPEC) == [
        "dw_verify_z: `compare` is c(\"size\", \"sha256\") by default in R and 'sha256' in Python"]


def test_a_difference_that_is_listed_but_gone():
    spec = copy.deepcopy(SPEC)
    spec["different"]["dw_root"] = {"kind": "no longer true"}
    assert check.signature_problems(API, spec) == ["dw_root: `kind` is listed in `different`, but R and Python agree"]
