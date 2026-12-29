"""``dw_api_fetch(api="csv")``: flat CSV at a URL.

Python mirror of the two ``csv`` tests in
``r/tests/testthat/test-dw_api.R``, plus the producer cache round trip
and the reviewer refusal.  No network: every "URL" is a local file.
"""

from __future__ import annotations

import warnings

import pandas as pd
import pytest

import cso_toolkit as m
from cso_toolkit import _state
from cso_toolkit import dw_api


def _set_state(monkeypatch, **values) -> None:
    for key, value in values.items():
        monkeypatch.setattr(_state, key, value, raising=False)


@pytest.fixture
def producer(tmp_path, monkeypatch):
    raw = tmp_path / "raw"
    raw.mkdir()
    _set_state(
        monkeypatch,
        teamsRawData=str(raw), teamsRawDataCanonical=str(raw),
        teamsWrkDataCanonical=str(raw), teamsFolderCanonical=None,
        dw_mode="producer", dw_apis_allowed=True,
        dw_z_available=False, dwZDrive=None,
    )
    return raw


def _fetch(**kw):
    with warnings.catch_warnings():
        warnings.simplefilter("ignore", DeprecationWarning)
        return m.dw_api_fetch("csv", **kw)


def test_csv_is_a_supported_api():
    assert "csv" in dw_api._DISPATCH
    assert dw_api._fetch_exts("csv", {}) == ("csv",)


def test_dispatch_reaches_the_fetcher(producer, monkeypatch):
    # Mirrors R: a stub fetcher records its call, so dispatch is proved by
    # the call reaching it with the URL, not by the absence of one message.
    seen = {}

    def stub(url, **kw):
        seen["url"] = url
        return pd.DataFrame({"a": [1, 2]})

    monkeypatch.setitem(dw_api._DISPATCH, "csv", stub)
    out = _fetch(fetch_key="csv_dispatch_probe", url="https://example.org/probe.csv")
    assert seen == {"url": "https://example.org/probe.csv"}
    assert out["a"].tolist() == [1, 2]
    assert (producer / "_apis" / "csv" / "csv_dispatch_probe.csv").exists()


def test_fetcher_parses_a_csv_source(tmp_path):
    src = tmp_path / "src.csv"
    src.write_text("a,b\n1,x\n2,y\n", encoding="utf-8")
    out = dw_api._fetch_csv(str(src))
    assert isinstance(out, pd.DataFrame)
    assert list(out.columns) == ["a", "b"]
    assert out["a"].tolist() == ["1", "2"]     # as sent; the frozen copy is typed when it is read


def test_fetcher_passes_read_csv_options(tmp_path):
    src = tmp_path / "src.csv"
    src.write_text("a;b\n01;None\n", encoding="utf-8")
    # An option of the layout keeps the cells as sent; one about types gives pandas' rules.
    assert dw_api._fetch_csv(str(src), sep=";").iloc[0].tolist() == ["01", "None"]
    typed = dw_api._fetch_csv(str(src), delimiter=";", na_values=["-"])
    assert typed["a"].tolist() == [1] and typed["b"].isna().all()


def test_producer_caches_and_refresh_replaces(producer, tmp_path):
    src = tmp_path / "src.csv"
    src.write_text("a,b\n1,x\n", encoding="utf-8")
    assert _fetch(fetch_key="k", url=str(src))["a"].tolist() == [1]
    cache = producer / "_apis" / "csv" / "k.csv"
    assert cache.exists()
    assert cache.with_name("k.csv.provenance.json").exists()
    src.write_text("a,b\n2,y\n", encoding="utf-8")
    # Without refresh the cache is a hit and is not replaced.
    assert _fetch(fetch_key="k", url=str(src))["a"].tolist() == [1]
    assert _fetch(fetch_key="k", url=str(src), overwrite=True)["a"].tolist() == [2]


def test_reviewer_without_cache_refuses(tmp_path, monkeypatch):
    raw = tmp_path / "raw"
    raw.mkdir()
    _set_state(
        monkeypatch,
        teamsRawData=str(raw), teamsRawDataCanonical=str(raw),
        teamsWrkDataCanonical=str(raw), teamsFolderCanonical=None,
        dw_mode="reviewer", dw_apis_allowed=False,
        dw_z_available=False, dwZDrive=None,
    )
    src = tmp_path / "src.csv"
    src.write_text("a\n1\n", encoding="utf-8")
    with pytest.raises(PermissionError) as err:
        _fetch(fetch_key="k", url=str(src))
    msg = str(err.value)
    assert msg.startswith("[cso_toolkit.dw_api] NETWORK_NOT_ALLOWED: Reviewer mode forbids live API calls.")
    assert "Call:   dw_api_fetch('csv', fetch_key='k')" in msg
    assert "Why: no frozen copy at " in msg
    assert "Fix:" in msg


@pytest.mark.parametrize("ext", ["csv", "parquet", "xlsx", "dta"])
def test_a_copy_reads_the_same_whatever_its_format(producer, tmp_path, ext):
    # A text copy keeps the cells as sent; a format that has types holds the
    # types dw_use() gives them.
    src = tmp_path / "src.csv"
    src.write_text("n,t,g\n1,x,1.5\n2,None,\n3,z,#N/A\n", encoding="utf-8")
    out = _fetch(fetch_key="k", url=str(src), ext=ext)
    assert out["n"].tolist() == [1, 2, 3]
    assert out["t"].tolist() == ["x", "None", "z"]
    assert out["g"].isna().tolist() == [False, True, True]
    assert out["g"].iloc[0] == 1.5
