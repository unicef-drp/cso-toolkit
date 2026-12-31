"""A producer's saves in a project that sets ``places`` (v0.23.0): what the
parity case places_save leaves out. A project without the block, a reviewer, a
workbook saved again with other bytes, a pickle, and an earlier copy on Teams
that must outlive a failed one.
"""

import json
import shutil
import subprocess
from pathlib import Path

import pandas as pd
import pytest

import cso_toolkit as m
from cso_test_helpers import require_test_dep
from cso_toolkit import _state
from cso_toolkit.dw_project import _base_key, _base_set

BOOKS = Path(__file__).resolve().parents[2] / "conformance" / "fixtures" / "workbook"

pytestmark = pytest.mark.skipif(shutil.which("git") is None, reason="git not on PATH")


def _clone(tmp_path, places=True, mode="producer"):
    d = tmp_path.resolve()
    for x in ("a/01/wrk", "box", "teams/raw", "teams/wrk", "z"):
        (d / x).mkdir(parents=True)
    subprocess.run(["git", "-C", str(d / "a"), "init", "-q"], check=True)
    block = "places:\n  default: repo\n  repo_raw: 01/raw\n  repo_wrk: 01/wrk\n" if places else ""
    (d / "a/cso_project.yml").write_text("schema: cso_project/1\n" + block, encoding="utf-8")
    (d / "a/.gitignore").write_text("01/**\n!01/**/\n!01/**/*.provenance.json\n.dw_base/\n", encoding="utf-8")
    teams = str(d / "teams")
    _state.configure(rootFolder=str(d / "a"), dw_mode=mode, teamsFolder=teams, teamsFolderCanonical=teams,
                     teamsRawData=teams + "/raw", teamsRawDataCanonical=teams + "/raw",
                     teamsWrkData=teams + "/wrk" if mode == "producer" else str(d / "box"), teamsWrkDataCanonical=teams + "/wrk",
                     dwZDrive=str(d / "z"), dw_z_available=True, dw_records_dir=None)
    return d


def _row(v):
    return pd.DataFrame({"id": [1], "v": [v]})


def _again(x, f):
    return m.dw_save(x, str(f), overwrite=True, force=True)


def test_without_places_a_save_is_as_before(tmp_path):
    d = _clone(tmp_path, places=False)
    f = d / "teams/wrk/t.csv"
    _again(_row(1), f)
    assert "places" not in json.loads((d / "teams/wrk/t.csv.provenance.json").read_text(encoding="utf-8"))
    assert not (d / "a/.dw_base").exists() and not (d / "a/01/wrk/t.csv").exists()
    with pytest.raises(ValueError, match="original"):
        m.dw_save(_row(1), str(d / "teams/wrk/u.csv"), original="teams")
    assert not (d / "teams/wrk/u.csv").exists()


def test_a_reviewer_saves_in_the_sandbox(tmp_path):
    d = _clone(tmp_path, mode="reviewer")
    m.dw_save(_row(1), str(d / "box/t.csv"), review=False)
    assert (d / "box/t.csv").is_file()
    assert not [f for p in ("a/01", "teams", "z") for f in (d / p).rglob("*") if f.is_file()]
    assert not (d / "a/.dw_base").exists()


def test_a_workbook_with_the_same_content_is_not_a_change(tmp_path):
    require_test_dep("openpyxl")
    d = _clone(tmp_path)
    f = d / "teams/wrk/t.xlsx"
    # As a save here left it, then as SharePoint packs it again.
    shutil.copy(BOOKS / "as_saved.xlsx", d / "a/01/wrk/t.xlsx")
    _base_set(d / "a", "wrk/t.xlsx", _base_key(BOOKS / "as_saved.xlsx"))
    shutil.copy(BOOKS / "repackaged.xlsx", f)
    _again(_row(2), f)
    shutil.copy(BOOKS / "one_cell.xlsx", f)
    with pytest.raises(Exception, match="has changed since"):
        _again(_row(3), f)


def test_a_pickle_gets_a_record_in_the_three_places(tmp_path):
    d = _clone(tmp_path)
    _again(_row(1), d / "a/01/wrk/t.pkl")
    for p in ("a/01/wrk", "teams/wrk", "z/wrk"):
        assert (d / p / "t.pkl").is_file()
        assert json.loads((d / p / "t.pkl.provenance.json").read_text(encoding="utf-8"))["path"] == "wrk/t.pkl"


def test_a_failed_copy_leaves_the_earlier_pair_on_teams(tmp_path):
    d = _clone(tmp_path)
    f, rec, tmp = (d / "teams/wrk" / n for n in ("t.csv", "t.csv.provenance.json", "t.csv.tmp"))
    _again(_row(1), f)
    was = rec.read_bytes()
    tmp.mkdir()
    with pytest.raises(OSError, match="copy on Teams could not be made"):
        _again(_row(2), f)
    assert f.read_text().splitlines()[1] == "1,1" and rec.read_bytes() == was
    assert (d / "a/01/wrk/t.csv").read_text().splitlines()[1] == "1,2"
    shutil.rmtree(tmp)
    # The local file is the newer one, so saving again needs no takeover.
    _again(_row(2), f)
    assert f.read_text().splitlines()[1] == "1,2"
