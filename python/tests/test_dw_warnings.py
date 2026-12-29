"""Warnings with a code (#602).

The parity case ``warning_codes`` checks the fields and the levels across
languages; ``conformance/tests/test_warning_codes.py`` checks the tables.
Mirror: ``r/tests/testthat/test-dw_warnings.R``.
"""
from __future__ import annotations

import json
import pickle
import re
import warnings

import pandas as pd
import pytest

from cso_toolkit import DwWarning, _state, dw_api, dw_api_fetch, dw_warnings
from cso_toolkit.dw_warnings import _FIELDS, _warn, _warn_file


@pytest.fixture
def raw(tmp_path, monkeypatch):
    """A raw-data folder with one frozen copy that has no record."""
    (tmp_path / "_apis" / "csv").mkdir(parents=True)
    (tmp_path / "_apis" / "csv" / "bare.csv").write_text("a\n1\n", encoding="utf-8")
    monkeypatch.delenv("CSO_RUN_DIR", raising=False)
    _state.configure(teamsRawData=str(tmp_path), teamsRawDataCanonical=str(tmp_path), dw_mode="producer",
                     dw_apis_allowed=True, dw_z_available=False)
    dw_warnings(clear=True)
    yield tmp_path
    dw_warnings(clear=True)


def test_a_copy_with_no_record_is_read_with_a_warning(raw):
    with pytest.warns(DwWarning, match="FETCH_NO_RECORD") as caught:
        assert list(dw_api_fetch("csv", "bare")["a"]) == [1]
    w = caught[0].message
    assert w.code == "FETCH_NO_RECORD" and w.dw["path"].endswith("bare.csv")
    assert re.match(r"\[cso_toolkit.dw_api_fetch\] FETCH_NO_RECORD: .*\n  File: .*bare\.csv\n  Why: .*\n  Fix: ", str(w))
    assert caught[0].filename == __file__
    seen = dw_warnings()
    assert list(seen.columns) == _FIELDS and list(seen["level"]) == ["warning"]
    assert re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ", seen["at"][0])


def test_the_same_line_warns_every_time(raw):
    with warnings.catch_warnings(record=True) as shown:
        warnings.resetwarnings()  # Python's own rule: once for each line of code
        for _ in range(2):
            dw_api_fetch("csv", "bare")
    assert [w.category for w in shown] == [DwWarning, DwWarning]


def test_a_new_fetch_is_a_note_and_an_overwrite_is_not_new(raw, monkeypatch, capsys):
    monkeypatch.setenv("CSO_USER_ID", "Data team")
    monkeypatch.setitem(dw_api._DISPATCH, "csv", lambda **kw: pd.DataFrame({"a": [1, 2]}))
    with warnings.catch_warnings():
        warnings.simplefilter("error")
        dw_api_fetch("csv", "fresh", url="u")
    assert re.search(r"FETCH_NEW \(note\): csv/fresh had no frozen copy", capsys.readouterr().err)
    seen = dw_warnings(clear=True)
    assert [seen[k][0] for k in ("code", "level", "fetched_by", "fetched_with")] == \
        ["FETCH_NEW", "note", "Data team", "Python"]
    dw_api_fetch("csv", "fresh", url="u")
    dw_api_fetch("csv", "fresh", url="u", overwrite=True)
    assert list(dw_warnings()["code"]) == ["FETCH_REPLACED"]


def test_a_run_folder_gets_one_line_each(raw, monkeypatch):
    run = raw / "run"
    run.mkdir()
    monkeypatch.setenv("CSO_RUN_DIR", str(run))
    with pytest.warns(DwWarning):
        dw_api_fetch("csv", "bare")
    _warn("FETCH_NEW", "f", "caf\u00e9", why="w", fix="x")
    lines = [json.loads(x) for x in (run / "warnings.jsonl").read_text(encoding="utf-8").splitlines()]
    assert [x["code"] for x in lines] == ["FETCH_NO_RECORD", "FETCH_NEW"]
    assert list(lines[0]) == _FIELDS and lines[1]["message"] == "caf\u00e9" and lines[1]["path"] is None


def test_an_unknown_code_stops():
    with pytest.raises(ValueError, match="Unknown warning code NOT_A_CODE"):
        _warn("NOT_A_CODE", "f", "m", why="w", fix="x")


def test_a_files_record_gives_what_it_has(tmp_path):
    f = tmp_path / "old.pkl"
    f.write_bytes(pickle.dumps(1))
    side = tmp_path / "old.pkl.provenance.json"
    assert _warn_file(str(f))["fetched_with"] == "Python"
    side.write_text(json.dumps({"user": "jdoe", "written_at": "2026-01-01T00:00:00+0000"}), encoding="utf-8")
    x = _warn_file(str(f))
    assert (x["fetched_by"], x["fetched_at"]) == ("jdoe", "2026-01-01T00:00:00+0000")
    side.write_text("{not json", encoding="utf-8")
    assert _warn_file(str(f))["fetched_by"] is None
