"""A source of the caller's own: ``fetch=`` and ``request=`` (#608).

The parity case fetch_own_source checks what the languages share; here are the
messages, the errors of the caller's function and what the record keeps.
Mirrors r/tests/testthat/test-dw_api-own.R and stata/tests/test_dw_api_own.do.
"""

from __future__ import annotations

import json

import pandas as pd
import pytest

from cso_toolkit import DwError, _state, dw_api_fetch, dw_warnings


@pytest.fixture
def raw(tmp_path, monkeypatch):
    for k, v in {"teamsRawData": str(tmp_path), "teamsRawDataCanonical": str(tmp_path), "teamsFolderCanonical": None,
                 "dw_mode": "producer", "dw_apis_allowed": True, "dw_z_available": None, "dwZDrive": None}.items():
        monkeypatch.setattr(_state, k, v, raising=False)
    monkeypatch.delenv("CSO_RUN_DIR", raising=False)
    dw_warnings(clear=True)
    return tmp_path / "_apis" / "mine"


def table():
    return pd.DataFrame({"iso": ["AAA"], "v": [1.5]})


def record(raw, key="k"):
    return json.loads((raw / f"{key}.csv.provenance.json").read_text(encoding="utf-8"))["metadata"]


def test_an_error_of_the_function_is_shown_as_it_is_and_nothing_is_frozen(raw):
    def broken():
        raise RuntimeError("the source said 503")

    with pytest.raises(RuntimeError, match="^the source said 503$"):
        dw_api_fetch("mine", "k", fetch=broken)
    assert not (raw / "k.csv").exists()


def test_not_a_table_is_refused_with_its_type(raw):
    with pytest.raises(TypeError, match=r"gave an object of class dict for mine, not a table, so nothing was frozen"):
        dw_api_fetch("mine", "k", fetch=lambda: {"v": 1})
    assert not (raw / "k.csv").exists()


@pytest.mark.parametrize("kw, said", [
    ({"fetch": 3}, "fetch must be a function without arguments"),
    ({"fetch": table, "request": [2025]}, "request must be a mapping"),
    ({"fetch": table, "url": "x"}, "Not an argument of a source of your own: url"),
])
def test_wrong_calls_say_what_to_give(raw, kw, said):
    with pytest.raises((TypeError, ValueError), match=said):
        dw_api_fetch("mine", "k", **kw)


@pytest.mark.parametrize("api", ["uis", "UIS"])
def test_a_source_the_toolkit_fetches_itself_is_refused_before_the_function_runs(raw, api):
    ran = []
    with pytest.raises((TypeError, ValueError), match="uis is a source the toolkit fetches itself"):
        dw_api_fetch(api, "k", fetch=lambda: ran.append(1))
    assert ran == []


def test_an_unknown_source_without_a_function_names_the_way_out(raw):
    with pytest.raises(ValueError, match="pass a function that returns its data as `?fetch"):
        dw_api_fetch("mine", "k")


def test_the_record_keeps_the_request_and_the_callers_metadata(raw):
    dw_api_fetch("mine", "k", fetch=table, request={"year": 2025, "api_key": "s3cret"}, metadata={"note": "by hand"})
    text = (raw / "k.csv.provenance.json").read_text(encoding="utf-8")
    assert "s3cret" not in text
    m = record(raw)
    assert m["request"] == {"year": "2025"} and m["note"] == "by hand" and m["api"] == "mine"


def test_another_request_stops_and_names_what_differs(raw):
    dw_api_fetch("mine", "k", fetch=table, request={"year": 2025})
    with pytest.raises(DwError, match="year") as e:
        dw_api_fetch("mine", "k", fetch=table, request={"year": 2024})
    assert e.value.code == "FETCH_REQUEST_DIFFERS"


@pytest.mark.parametrize("name", ["r:year", "k", "k.year", "python:year", "?:year"])
def test_every_name_of_the_request_is_compared(raw, name):
    dw_api_fetch("mine", "k", fetch=table, request={name: 2025})
    assert len(dw_api_fetch("mine", "k", fetch=table, request={name: 2025})) == 1
    with pytest.raises(DwError) as e:
        dw_api_fetch("mine", "k", fetch=table, request={name: 2024})
    assert e.value.code == "FETCH_REQUEST_DIFFERS"


def test_no_credential_inside_a_text_reaches_the_record(raw):
    dw_api_fetch("mine", "k", fetch=table, request={
        "query": "year=2025&api_key=s3cret", "more": ["?token=s3cret&a=1", ("password", "s3cret")], "filter": "v=1"})
    assert "s3cret" not in (raw / "k.csv.provenance.json").read_text(encoding="utf-8")
    r = record(raw)["request"]
    assert r["query"] == "year=2025&api_key=<redacted>" and r["filter"] == "v=1"


def test_a_table_without_columns_is_refused_and_one_without_rows_is_kept(raw):
    with pytest.raises(ValueError, match="gave a table without columns for mine, so nothing was frozen"):
        dw_api_fetch("mine", "k", fetch=pd.DataFrame)
    assert not (raw / "k.csv").exists()
    out = dw_api_fetch("mine", "k", fetch=lambda: table().iloc[:0])
    assert list(out.columns) == ["iso", "v"] and len(out) == 0


def test_an_edited_copy_of_an_own_source_stops_like_any_other(raw):
    dw_api_fetch("mine", "k", fetch=table)
    (raw / "k.csv").write_text("iso,v\nAAA,9\n", encoding="utf-8")
    with pytest.raises(DwError) as e:
        dw_api_fetch("mine", "k", fetch=table)
    assert e.value.code == "FETCH_COPY_CHANGED"


def test_an_overwrite_keeps_the_earlier_copy(raw):
    dw_api_fetch("mine", "k", fetch=table)
    dw_api_fetch("mine", "k", fetch=lambda: table().assign(v=2.5), overwrite=True)
    assert len(list((raw / "_superseded").glob("*.csv"))) == 1
    assert dw_api_fetch("mine", "k")["v"].tolist() == [2.5]
