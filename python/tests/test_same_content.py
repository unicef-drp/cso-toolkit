"""An Excel file that SharePoint repackaged is the same file (#679): what
dw_save() records, the publisher's check, and a reviewer's read.

The parity case ``same_content`` compares dw_use() and dw_verify_z() in the
three languages. Mirrors: r/tests/testthat/test-same_content.R,
stata/tests/test_same_content.do.
"""

from __future__ import annotations

import json
import warnings
import zipfile
from pathlib import Path
from types import SimpleNamespace

import pandas as pd
import pytest

import cso_toolkit as m
from cso_toolkit import _state, dw_io

BOOKS = Path(__file__).resolve().parents[2] / "conformance/fixtures/workbook"


def side(f: Path) -> Path:
    return Path(f"{f}.provenance.json")


@pytest.fixture
def book(tmp_path, monkeypatch):
    """A workbook in the deposit and on Z:, with the producer's records of it."""
    for name in ("CSO_USER_ID", "CSO_RUN_DIR"):
        monkeypatch.delenv(name, raising=False)
    monkeypatch.setenv("USERNAME", "ana")

    def make(on_teams: str, on_z: str = "as_saved", content: bool = True, mode: str = "producer") -> SimpleNamespace:
        top = tmp_path / f"p{len(list(tmp_path.iterdir()))}"
        for f in ("teams/raw", "teams/wrk/s1", "z/wrk/s1", "sand/raw", "sand/wrk"):
            (top / f).mkdir(parents=True)
        t = top.as_posix()
        here = f"{t}/{'sand' if mode == 'reviewer' else 'teams'}"
        _state.configure(dw_mode=mode, teamsFolder=here, teamsFolderCanonical=f"{t}/teams",
                         teamsRawData=f"{here}/raw", teamsRawDataCanonical=f"{t}/teams/raw",
                         teamsWrkData=f"{here}/wrk", teamsWrkDataCanonical=f"{t}/teams/wrk",
                         dwZDrive=f"{t}/z", dw_z_available=True, dw_records_dir=f"{t}/records", dw_verbose=False)
        x, z = top / "teams/wrk/s1/x.xlsx", top / "z/wrk/s1/x.xlsx"
        x.write_bytes((BOOKS / f"{on_teams}.xlsx").read_bytes())
        z.write_bytes((BOOKS / f"{on_z}.xlsx").read_bytes())
        r = {"user": "ana", "written_at": "2026-12-28T10:00:00Z", "sha256": dw_io._sha256_file(BOOKS / "as_saved.xlsx")}
        if content:
            r["content_sha256"] = dw_io._content_sha256(BOOKS / "as_saved.xlsx")
        for f in (x, z):
            side(f).write_text(json.dumps(r), encoding="utf-8")
        return SimpleNamespace(top=top, x=x, z=z)
    return make


def codes(call) -> list:
    """The codes of a call, each once, in order."""
    m.dw_warnings(clear=True)
    with warnings.catch_warnings():
        warnings.simplefilter("ignore")
        call()
    return sorted(set(m.dw_warnings(clear=True)["code"]))


def published(p) -> list:
    return codes(lambda: m.dw_publish(str(p.x), "IND_X", "2026-01", "s1"))


def test_dw_save_records_the_checksum_of_a_workbooks_content_after_its_sha256(book):
    p = book("as_saved")
    x = pd.DataFrame({"id": ["a", "b"], "v": [1, 2]})
    f = p.top / "teams/wrk/s1/new.xlsx"
    m.dw_save(x, str(f), isid=["id"])
    r = json.loads(side(f).read_text(encoding="utf-8"))
    assert r["content_sha256"] == dw_io._content_sha256(f)
    assert list(r)[list(r).index("sha256") + 1] == "content_sha256"
    g = p.top / "teams/wrk/s1/new.csv"
    m.dw_save(x, str(g), isid=["id"])
    assert "content_sha256" not in json.loads(side(g).read_text(encoding="utf-8"))


def test_a_publisher_is_not_told_of_a_repackaged_workbook_and_is_told_of_a_changed_one(book):
    assert published(book("repackaged")) == []
    assert published(book("one_cell")) == ["PUBLISH_COPIES_DIFFER", "PUBLISH_RECORD_DIFFERS"]
    assert published(book("one_cell", "one_cell")) == ["PUBLISH_RECORD_DIFFERS"]


def test_without_the_checksum_of_the_content_a_workbook_that_differs_from_its_record_is_not_told(book):
    assert published(book("one_cell", "one_cell", content=False)) == []


def test_a_damaged_workbook_has_no_checksum_and_is_not_the_same_as_another(tmp_path):
    whole = (BOOKS / "as_saved.xlsx").read_bytes()
    with zipfile.ZipFile(BOOKS / "as_saved.xlsx") as z:
        i = z.getinfo("xl/worksheets/sheet1.xml")
    at = i.header_offset + 30 + len(i.filename)
    a, b = tmp_path / "a.xlsx", tmp_path / "b.xlsx"
    a.write_bytes(whole[:at] + b"\xff" * 20 + whole[at + 20:])
    b.write_bytes(whole[:len(whole) // 2])
    assert dw_io._content_sha256(a) is None and dw_io._content_sha256(b) is None
    assert not dw_io._same_record(a, b)


def test_a_review_finds_the_same_workbook_on_z_or_another(book):
    from cso_toolkit.dw_review import _z_check
    seen = []

    def look(p):
        return lambda: seen.append(_z_check("dw_use", str(p.x), "not reproduced", None, "none")["status"])
    assert codes(look(book("repackaged", mode="reviewer"))) == []
    assert codes(look(book("one_cell", mode="reviewer"))) == ["REVIEW_Z_DIFFERS"]
    assert seen == ["same", "differs"]


def test_a_repackaged_workbook_is_added_to_z_when_it_is_not_there_and_a_changed_one_is_not(book):
    p = book("repackaged", mode="reviewer")
    p.z.unlink()
    side(p.z).unlink()
    assert codes(lambda: m.dw_use(str(p.x), fill_z="all")) == ["REVIEW_Z_FILLED", "USE_COPIES_DIFFER"]  # missing when it was read
    assert p.z.read_bytes() == p.x.read_bytes()
    p = book("one_cell", mode="reviewer")
    p.z.unlink()
    side(p.z).unlink()
    assert "REVIEW_Z_NOT_FILLED" in codes(lambda: m.dw_use(str(p.x), fill_z="all"))
    assert not p.z.exists()
