"""dw_download_raw(), dw_unzip() and dw_use() on a web address in a project that
sets ``places`` (v0.23.0), and a workbook that SharePoint changed. The R tests
are the same (test-dw_download-places.R).
"""

import json
import shutil
import urllib.request

import pytest

import cso_toolkit as m
from cso_test_helpers import fetch_clone, fixture_path, require_test_dep
from cso_toolkit import _state
from cso_toolkit.dw_project import _sha256_file

require_test_dep("openpyxl")

pytestmark = [pytest.mark.skipif(shutil.which("git") is None, reason="git not on PATH"),
              pytest.mark.filterwarnings("ignore")]
COPIED = {"repo": "original", "teams": "copy", "z": "copy"}


def _three(d, name):
    return [d / p / name for p in ("a/01/raw", "teams/raw", "z/raw")]


def _rec(f):
    return json.loads(f.with_name(f.name + ".provenance.json").read_text(encoding="utf-8"))


def _codes():
    return set(m.dw_warnings(clear=True)["code"])


def _book(n):
    return fixture_path("workbook", f"{n}.xlsx")


@pytest.fixture
def d(tmp_path):
    out = fetch_clone(tmp_path)
    (out / "site").mkdir()
    shutil.copy(_book("as_saved"), out / "site/b.xlsx")
    _state.configure(dw_url_allowlist=["^file://"])
    return out


def _get(d, **kw):
    return m.dw_download_raw((d / "site/b.xlsx").as_uri(), "src/b.xlsx", verbose=False, **kw)["status"][0]


def test_a_download_is_kept_in_the_three_places_with_one_record(d):
    assert _get(d) == "new"
    f = _three(d, "src/b.xlsx")
    assert len({_sha256_file(str(x)) for x in f}) == 1
    recs = [_rec(x) for x in f]
    assert recs[0] == recs[1] == recs[2]
    assert recs[0]["path"] == "raw/src/b.xlsx" and recs[0]["places"] == COPIED
    assert b"\r" not in f[0].with_name("b.xlsx.provenance.json").read_bytes()
    # What SharePoint does to it is no change; another cell is.
    shutil.copy(_book("repackaged"), f[1])
    assert _get(d) == "same"
    _codes()
    m.dw_use(str(f[1]))
    assert _codes() == set()
    shutil.copy(_book("one_cell"), f[1])
    with pytest.raises(FileExistsError):
        _get(d)
    assert _get(d, overwrite=True) == "replaced"
    assert len(list((f[1].parent / "_superseded").glob("*.xlsx"))) == 1


def test_another_clones_download_is_not_new_and_keeps_who_saved_it(d, monkeypatch):
    monkeypatch.setenv("CSO_USER_ID", "ana")
    _get(d)
    shutil.rmtree(d / "a/01/raw/src")
    shutil.rmtree(d / "a/.dw_base")
    monkeypatch.setenv("CSO_USER_ID", "ben")
    assert _get(d) == "same"
    rec = _rec(_three(d, "src/b.xlsx")[0])
    assert rec["user"] == "ana"
    assert [x["user"] for x in rec["metadata"]["downloads"]] == ["ana", "ben"]


def test_a_download_whose_copy_on_teams_fails_stops_and_says_so_in_the_record(d):
    f = _three(d, "src/b.xlsx")
    (d / "teams/raw/src/b.xlsx.part").mkdir(parents=True)
    with pytest.raises(OSError, match="its copy on Teams could not be made"):
        _get(d)
    assert "SAVE_COPY_FAILED" in _codes()
    assert [x.exists() for x in f] == [True, False, True]
    assert _rec(f[0])["places"] == {"repo": "original", "teams": "failed", "z": "copy"}


def test_with_the_home_on_teams_the_repository_has_the_record_only(d):
    with (d / "a/cso_project.yml").open("a", encoding="utf-8") as fh:
        fh.write("  raw/src: teams\n")
    _get(d)
    f = _three(d, "src/b.xlsx")
    assert [x.exists() for x in f] == [False, True, True]
    assert [_rec(x)["places"] for x in f] == [{"repo": "manifest only", "teams": "original", "z": "copy"}] * 3


def test_the_files_of_a_zip_are_kept_in_the_three_places_and_the_zip_is_brought_here(d):
    (d / "teams/raw/src").mkdir()
    shutil.copy(fixture_path("download", "zip64.zip"), d / "teams/raw/src/e.zip")
    r = m.dw_unzip("src/e.zip", verbose=False)
    assert set(r["status"]) == {"new"}
    assert all("/a/01/raw/src/e/" in p for p in r["path"])
    assert (d / "a/01/raw/src/e.zip").exists()
    for x in r["file"]:
        recs = [_rec(f) for f in _three(d, x) if f.exists()]
        assert len(recs) == 3 and recs[0] == recs[1] == recs[2] and recs[0]["places"] == COPIED
    _codes()
    side = _three(d, r["file"][0])[0]
    side = side.with_name(side.name + ".provenance.json")
    before = side.read_bytes()
    assert set(m.dw_unzip("src/e.zip", verbose=False)["status"]) == {"same"}
    assert side.read_bytes() == before
    # Read by its name on Teams, without a question.
    m.dw_use(str(_three(d, r["file"][0])[1]))
    assert _codes() == set()


def test_a_web_address_frozen_inside_the_raw_data_follows_places(d, monkeypatch):
    calls = []

    def get(url, to):
        calls.append(url)
        with open(to, "wb") as fh:
            fh.write(b"id,v\n1,4\n")

    monkeypatch.setattr(urllib.request, "urlretrieve", get)
    _state.configure(dw_url_allowlist=["^https://example.org/"], dw_frozen_root=str(d / "teams/raw/web"))
    url = "https://example.org/x.csv"
    assert m.dw_use(url)["v"][0] == 4
    f = _three(d, "web/example.org/x.csv")
    assert all(x.exists() for x in f) and _rec(f[0])["places"] == COPIED
    f[1].unlink()
    assert m.dw_use(url)["v"][0] == 4 and len(calls) == 1
    # The copy that Teams never got is made at the next read.
    shutil.rmtree(d / "a/.dw_base")
    assert m.dw_use(url)["v"][0] == 4 and f[1].exists() and len(calls) == 1
    # A reviewer has the record only: the deposit's copy is read.
    f[0].unlink()
    for frozen in ("a/01/raw/web", "box/web"):
        _state.configure(dw_mode="reviewer", dw_apis_allowed=False, teamsRawData=str(d / "box"), dw_frozen_root=str(d / frozen))
        assert m.dw_use(url)["v"][0] == 4 and len(calls) == 1
    _state.configure(dw_mode="producer", dw_apis_allowed=True, teamsRawData=str(d / "teams/raw"))
    # Frozen elsewhere, it does not.
    _state.configure(dw_frozen_root=str(d / "a/_frozen"))
    m.dw_use(url)
    assert "places" not in _rec(d / "a/_frozen/example.org/x.csv")
