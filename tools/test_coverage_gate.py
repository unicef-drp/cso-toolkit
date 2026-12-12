"""Tests for tools/coverage_gate.py: both input formats, the floor, and the CI wiring.

    python -m pytest tools
"""
from __future__ import annotations

import importlib.util
import json
from pathlib import Path

import pytest

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
spec = importlib.util.spec_from_file_location("coverage_gate", HERE / "coverage_gate.py")
cg = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cg)


def r_json(tmp: Path, percent: float) -> Path:
    p = tmp / "coverage-r.json"
    p.write_text(json.dumps({"language": "r", "percent": percent,
                             "files": {"R/a.R": 100.0, "R/b.R": 40.0}}), encoding="utf-8")
    return p


def py_json(tmp: Path, percent: float) -> Path:
    """The shape `coverage json` writes, trimmed to the fields the gate reads."""
    p = tmp / "coverage.json"
    p.write_text(json.dumps({
        "totals": {"percent_covered": percent},
        "files": {"/x/cso_toolkit/dw_io.py": {"summary": {"percent_covered": 70.0}},
                  "/x/cso_toolkit/dw_pop.py": {"summary": {"percent_covered": 95.0}}},
    }), encoding="utf-8")
    return p


def floors(tmp: Path, r=90, python=83) -> Path:
    p = tmp / "floors.json"
    p.write_text(json.dumps({"r": r, "python": python}), encoding="utf-8")
    return p


def test_reads_both_formats(tmp_path):
    assert cg.read_coverage(r_json(tmp_path, 91.2)) == ("r", 91.2, {"a.R": 100.0, "b.R": 40.0})
    lang, pct, files = cg.read_coverage(py_json(tmp_path, 84.0))
    assert (lang, pct, files) == ("python", 84.0, {"dw_io.py": 70.0, "dw_pop.py": 95.0})


@pytest.mark.parametrize("percent, status", [(90.0, 0), (89.99, 1), (95.0, 0)])
def test_exit_status_follows_the_floor(tmp_path, percent, status, capsys, monkeypatch):
    monkeypatch.delenv("GITHUB_STEP_SUMMARY", raising=False)
    assert cg.main([str(r_json(tmp_path, percent)), "--floors", str(floors(tmp_path))]) == status
    out = capsys.readouterr().out
    assert ("FAIL" in out) == bool(status)
    assert out.index("b.R") < out.index("a.R")  # least covered first


def test_suggests_raising_a_floor_left_behind(tmp_path, capsys, monkeypatch):
    monkeypatch.delenv("GITHUB_STEP_SUMMARY", raising=False)
    cg.main([str(py_json(tmp_path, 86.4)), "--floors", str(floors(tmp_path))])
    assert "to 86" in capsys.readouterr().out
    cg.main([str(py_json(tmp_path, 84.0)), "--floors", str(floors(tmp_path))])
    assert "raise" not in capsys.readouterr().out


def test_writes_the_github_summary(tmp_path, monkeypatch):
    summary = tmp_path / "summary.md"
    monkeypatch.setenv("GITHUB_STEP_SUMMARY", str(summary))
    cg.main([str(py_json(tmp_path, 84.0)), "--floors", str(floors(tmp_path))])
    assert "Python line and branch coverage: 84.00%" in summary.read_text(encoding="utf-8")


def test_unreadable_input_is_status_2(tmp_path, capsys):
    bad = tmp_path / "bad.json"
    bad.write_text(json.dumps({"something": 1}), encoding="utf-8")
    assert cg.main([str(bad), "--floors", str(floors(tmp_path))]) == 2
    assert cg.main([str(r_json(tmp_path, 90)), "--floors", str(floors(tmp_path, r=120))]) == 2
    assert cg.main([str(tmp_path / "missing.json")]) == 2


def test_the_repository_floors_are_valid():
    for language in ("r", "python"):
        assert 0 < cg.read_floor(language, cg.FLOORS) <= 100


def test_ci_runs_the_gate_for_both_languages():
    py = (REPO / ".github/workflows/python-tests.yml").read_text(encoding="utf-8")
    r = (REPO / ".github/workflows/r-check.yml").read_text(encoding="utf-8")
    assert "tools/coverage_gate.py coverage.json" in py
    assert "tools/coverage.R" in r and "tools/coverage_gate.py coverage-r.json" in r
