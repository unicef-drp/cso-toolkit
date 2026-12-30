"""dw_use_fetch(), which reads a saved fetch and never calls the API, and the
fetches of a project that sets ``places`` (v0.23.0). The R tests are the same
(test-dw_api-places.R).
"""

import json
import pickle
import shutil

import pandas as pd
import pytest

import cso_toolkit as m
from cso_test_helpers import fetch_clone
from cso_toolkit import _state
from cso_toolkit.dw_project import _sha256_file

pytestmark = [pytest.mark.skipif(shutil.which("git") is None, reason="git not on PATH"),
              pytest.mark.filterwarnings("ignore")]


def _live():
    raise AssertionError("LIVE CALL")


def _codes():
    return set(m.dw_warnings(clear=True)["code"])


def _fetch(v=None, **kw):
    fetch = _live if v is None else (lambda: pd.DataFrame({"id": [1], "v": [v]}))
    return m.dw_api_fetch("mine", "a", fetch=fetch, request={"y": 1}, **kw)["v"][0]


def _saved(**kw):
    return m.dw_use_fetch("mine", "a", request={"y": 1}, **kw)["v"][0]


@pytest.mark.parametrize("mode", ["producer", "reviewer", "publisher"])
def test_reads_what_was_saved_and_stops_when_there_is_nothing(tmp_path, mode):
    d = fetch_clone(tmp_path, places=False)
    _state.configure(dw_mode=mode)
    with pytest.raises(FileNotFoundError, match="run 01_fetch.py first"):
        _saved(script="01_fetch.py")
    assert _codes() == {"FILE_NOT_FOUND"}
    assert not (d / "teams/raw/_apis").exists()
    _state.configure(dw_mode="producer")
    _fetch(1)
    _state.configure(dw_mode=mode)
    assert _saved() == 1
    with pytest.raises(m.DwError, match="y: frozen 1, asked 2"):
        m.dw_use_fetch("mine", "a", request={"y": 2})
    assert m.dw_use_fetch("mine", "a")["v"][0] == 1


def test_refuses_what_only_a_fetch_has():
    with pytest.raises(TypeError, match="is not an argument of dw_use_fetch"):
        m.dw_use_fetch("mine", "a", overwrite=True)


def test_reads_text_json_an_earlier_copy_and_an_old_pickle_without_writing(tmp_path):
    d = fetch_clone(tmp_path, places=False)
    at = d / "teams/raw/_apis"
    for x in ("http", "json_get", "mine"):
        (at / x).mkdir(parents=True)
    (at / "http/t.txt").write_bytes(b"a,b\n1,2\n")
    (at / "json_get/j.json").write_bytes(b'{"a": [1, 2]}')
    assert m.dw_use_fetch("http", "t") == "a,b\n1,2\n"
    assert m.dw_use_fetch("json_get", "j") == {"a": [1, 2]}
    (at / "mine/old.pkl").write_bytes(pickle.dumps(pd.DataFrame({"v": [7]})))
    assert m.dw_use_fetch("mine", "old")["v"][0] == 7
    assert "FETCH_OLD_FORMAT" in _codes()
    assert [p.name for p in (at / "mine").iterdir()] == ["old.pkl"]
    _fetch(1)
    _fetch(2, overwrite=True)
    inv = m.dw_api_inventory("mine", history=True)
    first = inv[(inv["fetch_key"] == "a") & ~inv["current"].astype(bool)].iloc[0]
    assert _saved(fetched_at=f"{first['fetched_at']}__{first['sha256'][:8]}") == 1
    assert m.dw_use(first["path"])["v"][0] == 1


def test_a_fetch_and_the_copy_it_replaces_are_kept_in_the_three_places(tmp_path):
    d = fetch_clone(tmp_path)
    assert _fetch(1) == 1
    every = [d / p / "_apis/mine" for p in ("a/01/raw", "teams/raw", "z/raw")]
    assert all((p / "a.csv").exists() and (p / "a.csv.provenance.json").exists() for p in every)
    rec = json.loads((every[0] / "a.csv.provenance.json").read_text(encoding="utf-8"))
    assert rec["path"] == "raw/_apis/mine/a.csv"
    assert rec["places"] == {"repo": "original", "teams": "copy", "z": "copy"}
    assert _fetch(2, overwrite=True) == 2
    assert all(len(list((p / "_superseded").glob("*.csv"))) == 1 for p in every)


def test_a_copy_teams_lacks_is_read_here_and_no_fetch_replaces_a_colleagues_unread(tmp_path):
    d = fetch_clone(tmp_path)
    _fetch(1)
    _codes()
    there = d / "teams/raw/_apis/mine/a.csv"
    side = there.with_name("a.csv.provenance.json")
    rec = json.loads(side.read_text(encoding="utf-8"))
    shutil.rmtree(d / "teams/raw/_apis")
    assert _fetch() == 1 and _saved() == 1
    assert _codes() == {"USE_LOCAL_COPY"}
    # A colleague fetches it again.
    there.parent.mkdir(parents=True)
    there.write_bytes(b"id,v\n1,9\n")
    rec["sha256"] = _sha256_file(str(there))
    side.write_text(json.dumps(rec), encoding="utf-8")
    # It stops before the API is called.
    with pytest.raises(PermissionError, match="FILE_DIFFERS|was not saved"):
        _fetch(overwrite=True)
    assert "FILE_DIFFERS" in _codes()
    assert _saved() == 9
    assert "USE_COPY_UPDATED" in _codes()
    assert _fetch(3, overwrite=True) == 3


def test_an_old_pickle_is_converted_into_the_three_places(tmp_path):
    d = fetch_clone(tmp_path)
    (d / "teams/raw/_apis/mine").mkdir(parents=True)
    (d / "teams/raw/_apis/mine/a.pkl").write_bytes(pickle.dumps(pd.DataFrame({"id": [1], "v": [5]})))
    assert _fetch() == 5
    assert all((d / p / "_apis/mine/a.csv").exists() for p in ("a/01/raw", "teams/raw", "z/raw"))
    assert _fetch() == 5


def test_the_world_banks_country_has_a_default_in_new_records(tmp_path, monkeypatch):
    d = fetch_clone(tmp_path, places=False)
    from cso_toolkit import dw_api
    monkeypatch.setitem(dw_api._DISPATCH, "wb", lambda **kw: pd.DataFrame({"iso3c": ["AAA"], "value": [1]}))
    m.dw_api_fetch("wb", "p", indicator="X")

    def read(**kw):
        return m.dw_use_fetch("wb", "p", indicator="X", **kw)["value"][0]

    monkeypatch.undo()
    assert read() == 1 and read(country="countries_only") == 1
    with pytest.raises(m.DwError, match="country: frozen countries_only, asked BRA"):
        read(country="BRA")
    side = d / "teams/raw/_apis/wb/p.csv.provenance.json"
    rec = json.loads(side.read_text(encoding="utf-8"))
    del rec["metadata"]["request"]["country"]
    side.write_text(json.dumps(rec), encoding="utf-8")
    assert read() == 1
    with pytest.raises(m.DwError, match=r"country: frozen \(not given\), asked countries_only"):
        read(country="countries_only")
