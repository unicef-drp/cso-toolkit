"""Warnings with a code (#602).

The parity case ``warning_codes`` checks the fields and the levels across
languages; ``conformance/tests/test_warning_codes.py`` checks the tables.
Mirror: ``r/tests/testthat/test-dw_warnings.R``.
"""
from __future__ import annotations

import json
import os
import pickle
import re
import subprocess
import sys
import warnings

import pandas as pd
import pytest

from cso_toolkit import DwDeprecationWarning, DwError, DwWarning, _state, dw_api, dw_api_fetch, dw_save, dw_use, dw_warnings
from cso_toolkit.dw_warnings import _FIELDS, _expecting, _no_credentials, _quiet, _warn, _warn_file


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


def test_what_the_toolkit_silences_in_a_call_of_its_own_is_not_kept_and_a_stop_still_stops(raw, tmp_path, monkeypatch):
    run = tmp_path / "run"
    run.mkdir()
    monkeypatch.setenv("CSO_RUN_DIR", str(run))

    def warn(code):
        return _warn(code, "f", "m", why="w", fix="x")

    with warnings.catch_warnings():
        warnings.simplefilter("error")
        with _quiet():
            warn("FETCH_NO_RECORD")
    with pytest.raises(DwError), _quiet():
        warn("FETCH_COPY_CHANGED")
    # Neither is kept: the caller deals with what its inner call finds.
    assert len(dw_warnings()) == 0 and not (run / "warnings.jsonl").exists()
    # And the switch is off again, after the stop too.
    with pytest.warns(DwWarning):
        warn("FETCH_NO_RECORD")


def test_an_argument_that_is_no_longer_used_is_still_a_deprecation_warning(tmp_path):
    with pytest.warns(DeprecationWarning) as rec:
        dw_save(pd.DataFrame({"a": [1]}), path=str(tmp_path / "a.csv"), mirror_to_z=True)
    w = rec[0].message
    assert isinstance(w, DwDeprecationWarning) and isinstance(w, DwWarning)
    assert w.code == "SAVE_ARGUMENT_IGNORED"
    # A script sees it: Python hides a DeprecationWarning unless it comes from __main__.
    code = ("import warnings, pandas as pd, sys\nfrom cso_toolkit import dw_save\n"
            "dw_save(pd.DataFrame({'a': [1]}), path=sys.argv[1], mirror_to_z=True)\n")
    script = tmp_path / "s.py"
    script.write_text(code, encoding="utf-8")
    out = subprocess.run([sys.executable, str(script), str(tmp_path / "b.csv")], capture_output=True, text=True,
                         env={**os.environ, "PYTHONPATH": os.pathsep.join(sys.path)})
    assert out.returncode == 0, out.stderr
    assert "SAVE_ARGUMENT_IGNORED" in out.stderr


def test_a_stop_is_still_the_error_it_was_and_can_be_pickled(tmp_path):
    with pytest.raises(FileNotFoundError) as e:
        dw_use(str(tmp_path / "none.csv"))
    assert isinstance(e.value, DwError) and e.value.code == "FILE_NOT_FOUND"
    assert str(e.value).startswith("[cso_toolkit.dw_use] FILE_NOT_FOUND: ")
    assert e.value.dw["why"] is None and e.value.dw["fix"]
    # Another process, such as a worker of a pool, sends it back whole.
    back = pickle.loads(pickle.dumps(e.value))
    assert type(back) is type(e.value) and back.code == "FILE_NOT_FOUND" and str(back) == str(e.value)


def test_a_stop_that_the_caller_expects_is_not_kept_and_another_one_is(tmp_path):
    dw_warnings(clear=True)
    with pytest.raises(DwError), _expecting("FILE_NOT_FOUND"):
        dw_use(str(tmp_path / "none.csv"))
    assert len(dw_warnings()) == 0
    (tmp_path / "a.xyz").write_text("a", encoding="utf-8")
    with pytest.raises(DwError), _expecting("FILE_NOT_FOUND"):
        dw_use(str(tmp_path / "a.xyz"))
    assert list(dw_warnings(clear=True)["code"]) == ["FORMAT_NOT_SUPPORTED"]


def test_no_credential_of_an_address_is_kept():
    dw_warnings(clear=True)
    item = "?a=1&to" + "ken=zz&design=2#x"
    with pytest.warns(DwWarning):
        _warn("FETCH_NO_RECORD", "f", f"From https://h.org/x{item} now.", why="w", fix="x")
    assert dw_warnings(clear=True)["message"][0] == "From https://h.org/x?a=1&to" + "ken=<redacted>&design=2#x now."
    login = "jdoe" + ":" + "pw"
    assert _no_credentials(f"See ftp://{login}@h.org/x") == "See ftp://<redacted>@h.org/x"
    assert _no_credentials("write to a@b.org, not https://h.org/a@b") == "write to a@b.org, not https://h.org/a@b"
