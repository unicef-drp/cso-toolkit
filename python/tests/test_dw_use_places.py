"""A producer's reads in a project that sets ``places`` (v0.23.0): what the
parity case places_use leaves out. A project without the block, a reviewer, the
toolkit's own reads, a workbook packed again with other bytes, a name that ends
in .csv.gz, and a copy that fails.
"""

import gzip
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

pytestmark = [pytest.mark.skipif(shutil.which("git") is None, reason="git not on PATH"),
              pytest.mark.filterwarnings("ignore")]


def _clone(d, places=True, mode="producer"):
    for x in ("a/01/wrk", "box", "teams/raw", "teams/wrk", "z/wrk"):
        (d / x).mkdir(parents=True)
    subprocess.run(["git", "-C", str(d / "a"), "init", "-q"], check=True)
    block = "places:\n  default: repo\n  repo_raw: 01/raw\n  repo_wrk: 01/wrk\n" if places else ""
    (d / "a/cso_project.yml").write_text("schema: cso_project/1\n" + block, encoding="utf-8")
    (d / "a/.gitignore").write_text("01/**\n!01/**/\n!01/**/*.provenance.json\n.dw_base/\n", encoding="utf-8")
    teams = str(d / "teams")
    _state.configure(rootFolder=str(d / "a"), dw_mode=mode, teamsFolder=teams, teamsFolderCanonical=teams,
                     teamsRawData=teams + "/raw", teamsRawDataCanonical=teams + "/raw",
                     teamsWrkData=teams + "/wrk" if mode == "producer" else str(d / "box"), teamsWrkDataCanonical=teams + "/wrk",
                     dwZDrive=str(d / "z"), dw_z_available=False, dw_records_dir=None)
    m.dw_warnings(clear=True)
    return d


def _put(f, v):
    f.write_bytes(b"id,v\n1,%d\n" % v)


def _v(f):
    return m.dw_use(str(f))["v"][0]


def _codes():
    return set(m.dw_warnings(clear=True)["code"])


@pytest.mark.parametrize("places, mode", [(False, "producer"), (True, "reviewer")])
def test_a_read_brings_nothing_without_places_or_for_a_reviewer(tmp_path, places, mode):
    d = _clone(tmp_path.resolve(), places, mode)
    _put(d / "teams/wrk/t.csv", 1)
    assert _v(d / "teams/wrk/t.csv") == 1
    assert not list((d / "a/01/wrk").iterdir()) and not (d / "a/.dw_base").exists()


def test_the_reference_of_a_comparison_is_read_where_it_is(tmp_path):
    d = _clone(tmp_path.resolve())
    _put(d / "teams/wrk/t.csv", 1)
    m.dw_compare(pd.DataFrame({"id": [1], "v": [1]}), str(d / "teams/wrk/t.csv"), by=["id"])
    assert not list((d / "a/01/wrk").iterdir()) and not (d / "a/.dw_base").exists()


def test_a_workbook_packed_again_is_the_same_file(tmp_path):
    require_test_dep("openpyxl")
    d = _clone(tmp_path.resolve())
    here, there = d / "a/01/wrk/t.xlsx", d / "teams/wrk/t.xlsx"
    shutil.copy(BOOKS / "as_saved.xlsx", here)
    _base_set(str(d / "a"), "wrk/t.xlsx", _base_key(str(here)))
    shutil.copy(BOOKS / "repackaged.xlsx", there)
    m.dw_use(str(there))
    assert here.read_bytes() == (BOOKS / "as_saved.xlsx").read_bytes()
    assert "USE_COPY_UPDATED" not in _codes()
    shutil.copy(BOOKS / "one_cell.xlsx", there)
    m.dw_use(str(there))
    assert here.read_bytes() == (BOOKS / "one_cell.xlsx").read_bytes()
    assert "USE_COPY_UPDATED" in _codes()
    assert len(list((d / "a/01/wrk/_superseded").glob("t__*.xlsx"))) == 1


def test_a_replaced_csv_gz_keeps_its_whole_ending(tmp_path):
    d = _clone(tmp_path.resolve())
    there = d / "teams/wrk/t.csv.gz"
    for v in (1, 2):
        there.write_bytes(gzip.compress(b"id,v\n1,%d\n" % v))
        assert _v(there) == v
    assert len(list((d / "a/01/wrk/_superseded").glob("t__*.csv.gz"))) == 1


@pytest.mark.parametrize("block", ["t.csv.tmp", "_superseded"])
def test_a_copy_that_fails_leaves_the_local_file_and_its_record(tmp_path, block):
    d = _clone(tmp_path.resolve())
    here, there = d / "a/01/wrk/t.csv", d / "teams/wrk/t.csv"
    rec = Path(f"{here}.provenance.json")
    _put(there, 1)
    _v(there)
    was = here.read_bytes(), rec.read_bytes()
    _put(there, 2)
    # A folder with the temporary name; a file where the folder should be.
    at = d / "a/01/wrk" / block
    at.write_text("x") if block == "_superseded" else at.mkdir()
    with pytest.raises(Exception, match="could not be brought"):
        _v(there)
    assert "COPY_DAMAGED" in _codes()
    assert (here.read_bytes(), rec.read_bytes()) == was
    at.unlink() if block == "_superseded" else shutil.rmtree(at)
    assert _v(there) == 2
