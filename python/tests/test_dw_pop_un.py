"""``dw_pop()`` with the UN population (#589).

The parity case ``pop_un`` checks the figures, the messages and the stops in
the three languages.  Here: what a producer's session fetches and freezes, and
frozen copies that cannot be used.  Mirrors: ``r/tests/testthat/test-dw_pop_un.R``
and ``stata/tests/test_dw_pop.do``.
"""

from __future__ import annotations

import importlib
import json
import shutil

import pandas as pd
import pytest
from cso_test_helpers import fixture_bytes, fixture_path

from cso_toolkit import _state, dw_pop, dw_warnings

mod = importlib.import_module("cso_toolkit.dw_pop")


@pytest.fixture()
def frozen(tmp_path):
    csv = tmp_path / "_apis" / "csv"
    csv.mkdir(parents=True)
    for f in ("total", "total_by_sex", "age_2023", "age_2025"):
        shutil.copyfile(fixture_path(f"un_population_{f}.csv"), csv / f"un_population_{f}.csv")
    _state.configure(teamsRawData=str(tmp_path), teamsRawDataCanonical=str(tmp_path),
                     dw_mode="producer", dw_apis_allowed=True)
    return tmp_path


def _scenario(**kw):
    return dw_pop(source="un", year=2025, type="projection", verbose=False, **kw)


def test_the_un_file_is_fetched_once_and_frozen_as_text(frozen, monkeypatch):
    calls = []
    monkeypatch.setattr(mod, "_pop_wpp_file", lambda: calls.append(1) or fixture_bytes("un_population_wpp.csv.gz"))
    first = _scenario(scenario="high")
    copy = frozen / "_apis" / "un_wpp" / "un_population_scenarios.csv"
    assert copy.read_bytes() == fixture_bytes("un_population_scenarios.csv")
    record = json.loads((copy.parent / (copy.name + ".provenance.json")).read_text(encoding="utf-8"))
    assert "WPP2024_TotalPopulationBySex.csv.gz" in json.dumps(record)
    assert _scenario(scenario="high").equals(first) and len(calls) == 1
    # The total is fetched again too: from the fixture, not from the network.
    api = importlib.import_module("cso_toolkit.dw_api")
    monkeypatch.setitem(api._DISPATCH, "csv", lambda url, **kw: pd.read_csv(fixture_path("un_population_total.csv")))
    _scenario(scenario="low", overwrite=True)
    assert len(calls) == 2


def test_the_medium_scenario_alone_does_not_need_the_un_file(frozen, monkeypatch):
    monkeypatch.setattr(mod, "_pop_wpp_file", lambda: pytest.fail("fetched"))
    assert _scenario(scenario="medium").equals(_scenario())
    # Estimates only: the scenario changes nothing, and nothing is fetched.
    out = dw_pop(source="un", year=2023, type=["estimate", "projection"], scenario="high", verbose=False)
    assert set(out["SCENARIO"]) == {"estimate"}


def test_the_urls_name_the_year_and_the_dataset(frozen, monkeypatch):
    seen = {}

    def fake(**kw):
        seen[kw["fetch_key"]] = kw["url"]
        return pd.read_csv(frozen / "_apis" / "csv" / f"{kw['fetch_key']}.csv")

    monkeypatch.setattr(mod, "dw_api_fetch", fake)
    dw_pop(source="un", year=[2023, 2025], type=["estimate", "projection"], age="5", verbose=False)
    assert "UNPD_DEMOGRAPHY" in seen["un_population_age_2023"]
    assert "UNPD_DM_PROJECTIONS" in seen["un_population_age_2025"]
    assert "startPeriod=2025&endPeriod=2025" in seen["un_population_age_2025"]


def test_a_missing_single_age_stops_the_call(frozen):
    p = frozen / "_apis" / "csv" / "un_population_age_2023.csv"
    p.write_bytes(b"".join(x for x in p.read_bytes().splitlines(True) if not x.startswith(b"AAA,DM_POP_TOT_AGE,_T,_T,Y07,")))
    with pytest.raises(ValueError, match=r"^\[cso_toolkit\.dw_pop\] Single ages are missing for AAA in 2023, so 6-11"):
        dw_pop(source="un", year=2023, age="6-11", verbose=False)
    assert len(dw_pop(source="un", year=2023, age="8-11", verbose=False)) == 3


@pytest.mark.parametrize("folder,name,call,who", [
    ("csv", "un_population_total", {}, "UNICEF Data Warehouse"),
    ("un_wpp", "un_population_scenarios", {"year": 2025, "type": "projection", "scenario": "low"}, "UN Population Division")])
def test_a_copy_without_the_columns_stops_and_names_them(frozen, folder, name, call, who):
    d = frozen / "_apis" / folder
    d.mkdir(exist_ok=True)
    (d / f"{name}.csv").write_text("a,b\n1,2\n", encoding="utf-8")
    with pytest.raises(RuntimeError, match=rf"Unexpected answer from the {who}: missing column"):
        dw_pop(source="un", verbose=False, **call)


def test_the_options_are_in_the_result_and_in_the_warnings(frozen):
    dw_warnings(clear=True)
    out = dw_pop(year=2025, type="projection", countries=["AAA", "BBB"], verbose=False)
    assert out.attrs["dw_pop_options"] == {
        "source": "un", "type": "projection", "scenario": "medium", "year": 2025, "age": "all ages", "sex": "_T",
        "countries": ["AAA", "BBB"], "defaults": ["source", "scenario", "age", "sex"]}
    got = dw_warnings(clear=True)
    assert list(got.loc[got["code"].str.startswith("POP_"), "level"]) == ["note", "warning"]


def test_countries_limit_who_is_warned_about(frozen):
    dw_warnings(clear=True)
    dw_pop(source="un", year=2023, age="0-4", countries="AAA", verbose=False)
    assert "POP_AGES_DIFFER" not in set(dw_warnings(clear=True)["code"])
