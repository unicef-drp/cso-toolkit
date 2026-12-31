"""Fixes for #240: timeout, the reviewer reason, sdmx version, the wb cache
shape, and the dw_nestweight weight check."""

from __future__ import annotations

import json
import types
import warnings
from pathlib import Path

import pandas as pd
import pytest

import cso_toolkit as m
from cso_toolkit import _state
from cso_toolkit import dw_api


def _set(monkeypatch, **values):
    for k, v in values.items():
        monkeypatch.setattr(_state, k, v, raising=False)


# ---- 1. timeout reaches the HTTP call ------------------------------------

def test_fetchers_take_a_timeout(monkeypatch):
    seen = []

    def fake_call(method, url, **kw):
        seen.append(kw.get("timeout"))
        return types.SimpleNamespace(content=b"{}" if url.endswith("json") else b"a\n1\n", headers={}, url=url)

    monkeypatch.setattr(dw_api, "_http_call", fake_call)
    dw_api._fetch_json_get("https://example.org/a.json")
    dw_api._fetch_json_get("https://example.org/a.json", timeout=5)
    dw_api._fetch_http("https://example.org/a.txt", timeout=7)
    out = dw_api._fetch_csv("https://example.org/a.csv", timeout=9)
    assert seen == [120, 5, 7, 9]
    assert out["a"].tolist() == ["1"]          # timeout did not reach read_csv


def test_timeout_passes_through_dw_api_fetch(tmp_path, monkeypatch):
    seen = []

    resp = types.SimpleNamespace(content=b"{}", headers={}, url="u")
    monkeypatch.setattr(dw_api, "_http_call",
                        lambda method, url, **kw: (seen.append(kw.get("timeout")), resp)[1])
    _set(monkeypatch, teamsRawData=str(tmp_path), teamsRawDataCanonical=str(tmp_path),
         teamsWrkDataCanonical=str(tmp_path), teamsFolderCanonical=None,
         dw_mode="producer", dw_apis_allowed=True, dw_z_available=False, dwZDrive=None)
    with warnings.catch_warnings():
        warnings.simplefilter("ignore", DeprecationWarning)
        m.dw_api_fetch("json_get", fetch_key="k", url="https://example.org/a.json", timeout=30)
    assert seen == [30]


# ---- 2. the reviewer stop says why ---------------------------------------

def test_overwrite_with_a_cache_and_apis_off_says_overwrite(tmp_path, monkeypatch):
    cache = tmp_path / "_apis" / "csv"
    cache.mkdir(parents=True)
    (cache / "k.csv").write_text("a\n1\n", encoding="utf-8")
    _set(monkeypatch, teamsRawData=str(tmp_path), teamsRawDataCanonical=str(tmp_path),
         dw_mode="producer", dw_apis_allowed=False)
    with pytest.raises(PermissionError, match="overwrite requested"):
        m.dw_api_fetch("csv", fetch_key="k", url="x.csv", overwrite=True)
    with pytest.raises(PermissionError, match="no frozen copy"):
        m.dw_api_fetch("csv", fetch_key="other", url="x.csv")


# ---- 3. sdmx version is not dropped silently -----------------------------

def _fake_sdmx(calls):
    class Client:
        def __init__(self, provider):
            calls.append(("client", provider))

        def data(self, flow, key=None, params=None):
            calls.append(("data", flow, key))
            return "msg"

    return types.SimpleNamespace(Client=Client, to_pandas=lambda msg: pd.DataFrame({"x": [1]}))


def test_sdmx_version_without_flowref_version_warns(monkeypatch):
    calls = []
    monkeypatch.setattr(dw_api, "_require", lambda *a, **k: _fake_sdmx(calls))
    with pytest.warns(UserWarning, match="AGENCY,FLOW,VERSION"):
        dw_api._fetch_sdmx("ILO", "DF_X", key="BRA", version="1.1")
    with warnings.catch_warnings():
        warnings.simplefilter("error")
        dw_api._fetch_sdmx("ILO", "DF_X", key="BRA")
        dw_api._fetch_sdmx("ILO", "ILO,DF_X,1.1", key="BRA", version="1.1")
    assert ("data", "ILO,DF_X,1.1", "BRA") in calls


def test_reg_471_ilo_sends_1_0_or_the_callers_version_without_a_warning(monkeypatch):
    calls = []
    monkeypatch.setattr(dw_api, "_require", lambda *a, **k: _fake_sdmx(calls))
    with warnings.catch_warnings():
        warnings.simplefilter("error")
        dw_api._fetch_ilo("DF_X", key="BRA")
        dw_api._fetch_ilo("DF_X", key="BRA", version="1.2")
        dw_api._fetch_ilo("ILO,DF_X,1.1", key="BRA")
        dw_api._fetch_ilo("DF_X", key="BRA", version=None)
    assert calls.count(("client", "ILO")) == 4
    assert [c for c in calls if c[0] == "data"] == [
        ("data", "ILO,DF_X,1.0", "BRA"),
        ("data", "ILO,DF_X,1.2", "BRA"),
        ("data", "ILO,DF_X,1.1", "BRA"),
        ("data", "DF_X", "BRA"),
    ]


# ---- 4. a Python wb cache has the long wbstats layout --------------------

FIX = Path(__file__).resolve().parents[2] / "conformance" / "fixtures"


def _world_bank(monkeypatch, asked):
    """Answer from wb_answer.json, a made-up answer in the World Bank's format."""
    answers = json.loads((FIX / "wb_answer.json").read_text(encoding="utf-8"))

    def call(method, url, params=None, timeout=None):
        asked.append((url.split("/v2/en/")[1], params))
        return types.SimpleNamespace(json=lambda: answers.get(url.rsplit("/", 1)[1], [{"message": [{"value": "not valid"}]}]))

    monkeypatch.setattr(dw_api, "_http_call", call)


def test_wb_fetch_returns_the_wbstats_layout(monkeypatch):
    asked = []
    _world_bank(monkeypatch, asked)
    out = dw_api._fetch_wb("SP.POP.TOTL", start_date=2020, end_date=2021)
    assert [u for u, _ in asked] == ["country", "country/all/indicator/SP.POP.TOTL"]
    assert asked[1][1]["date"] == "2020:2021"
    assert list(out.columns) == ["iso2c", "iso3c", "country", "date", "SP.POP.TOTL",
                                 "unit", "obs_status", "footnote", "last_updated"]
    assert out["iso3c"].tolist() == ["BRA", "BRA", "NAM", "NAM"]
    assert out["date"].tolist() == [2020, 2021, 2020, 2021]


def test_wb_fetch_country_is_a_word_or_codes_and_names(monkeypatch):
    asked = []
    _world_bank(monkeypatch, asked)
    assert len(dw_api._fetch_wb("SP.POP.TOTL", 2020, 2021, country="ALL")) == 8
    dw_api._fetch_wb("SP.POP.TOTL", 2020, 2021, country="aggregates_only")
    dw_api._fetch_wb("SP.POP.TOTL", 2020, 2021, country=["br", "Namibia", "BRA"])
    assert [u for u, _ in asked if u != "country"] == [f"country/{c}/indicator/SP.POP.TOTL" for c in ("all", "LIC;WLD", "BRA;NAM")]
    with pytest.raises(ValueError, match=r"Not a World Bank country or aggregate: ZZZ(?s:.*)Fix:"):
        dw_api._fetch_wb("SP.POP.TOTL", country=["BRA", "ZZZ"])
    with pytest.raises(RuntimeError, match="SOURCE_REFUSED: (?s:.*)not valid(?s:.*)Fix:"):
        dw_api._fetch_wb("NO.SUCH")


def test_wb_fetch_reads_every_page(monkeypatch):
    seen = []
    row = {"indicator": {"id": "X"}, "country": {"id": "BR", "value": "Brazil"}, "countryiso3code": "BRA", "value": 1}

    def call(method, url, params=None, timeout=None):
        page = int(params.get("page", 1))
        seen.append(page)
        return types.SimpleNamespace(json=lambda: [{"pages": 3, "lastupdated": "2026-01-02"}, [{**row, "date": str(2020 + page)}]])

    monkeypatch.setattr(dw_api, "_http_call", call)
    assert dw_api._fetch_wb("X", country="all")["date"].tolist() == [2021, 2022, 2023]
    assert seen == [1, 2, 3]


def test_a_record_of_r_before_v0220_names_the_countries_as_an_option():
    rec = {"metadata": {"request": {"indicator": "X", "r:country": "all"}}}
    assert dw_api._record_request(rec, "wb") == {"country": ["all"], "indicator": ["X"]}


def test_dw_pop_reads_a_cache_python_wrote(tmp_path, monkeypatch):
    _world_bank(monkeypatch, [])
    frame = dw_api._fetch_wb("SP.POP.TOTL", start_date=2020, end_date=2021)
    cache = tmp_path / "_apis" / "wb"
    cache.mkdir(parents=True)
    frame.to_csv(cache / "wb_population_sp_pop_totl.csv", index=False)
    _set(monkeypatch, teamsRawData=str(tmp_path), teamsRawDataCanonical=str(tmp_path),
         dw_apis_allowed=False)
    out = m.dw_pop(source="wb", verbose=False)
    assert list(out.columns) == ["REF_AREA", "TIME_PERIOD", "OBS_VALUE"]
    assert set(out["REF_AREA"]) == {"BRA", "NAM"}
    assert (out["TIME_PERIOD"] == 2021).all()


# ---- 5. dw_nestweight refuses a non-numeric weight -----------------------

def test_nestweight_refuses_a_text_weight():
    df = pd.DataFrame({"y": [1.0, None, 3.0], "s": ["a", "a", "b"], "w": ["1", "2", "x"]})
    with pytest.raises(TypeError, match="is not numeric"):
        m.dw_nestweight(df, value="y", by="s", weight="w")
