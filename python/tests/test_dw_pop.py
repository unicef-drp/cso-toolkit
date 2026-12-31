"""Regression tests for ``dw_pop`` (#17).

Python mirror of ``r/tests/testthat/test-dw_pop.R``.

Strategy: drop a fixture CSV at the cache path the helper looks up, then
exercise the latest-year, year-filter, and country-filter branches
without hitting the network.

Run with::

    pytest python/tests/test_dw_pop.py
"""

from __future__ import annotations

import shutil
import sys
import tempfile
from pathlib import Path

import pandas as pd
import pytest


def _bootstrap_package() -> None:
    """Make ``python/src/`` importable under the name ``cso_toolkit``."""
    try:
        import cso_toolkit  # noqa: F401
        return
    except ImportError:
        pass
    repo_root = Path(__file__).resolve().parents[2]
    src = repo_root / "python" / "src"
    tmpdir = Path(tempfile.mkdtemp(prefix="cso_toolkit_pytest_"))
    pkg_dir = tmpdir / "cso_toolkit"
    shutil.copytree(src, pkg_dir)
    sys.path.insert(0, str(tmpdir))


_bootstrap_package()

from cso_toolkit import _state, dw_pop  # noqa: E402


def _fixture() -> pd.DataFrame:
    """Three countries x three years, plus one NA-value bogus row so the
    complete-case filter is exercised."""
    return pd.DataFrame({
        "iso3c": ["BFA", "BFA", "BFA",
                  "MLI", "MLI", "MLI",
                  "NER", "NER", "NER",
                  "XXX"],
        "country": ["Burkina Faso", "Burkina Faso", "Burkina Faso",
                    "Mali", "Mali", "Mali",
                    "Niger", "Niger", "Niger",
                    "Bogus"],
        "date": [2021, 2022, 2023,
                 2021, 2022, 2023,
                 2021, 2022, 2023,
                 2023],
        "value": [22.1e6, 22.6e6, 23.2e6,
                  21.9e6, 22.6e6, 23.3e6,
                  25.1e6, 26.2e6, 27.2e6,
                  float("nan")],
    })


@pytest.fixture()
def cached_state(tmp_path: Path):
    """Drop the fixture CSV at the WB cache path and configure state."""
    cache_dir = tmp_path / "_apis" / "wb"
    cache_dir.mkdir(parents=True)
    _fixture().to_csv(cache_dir / "wb_population_sp_pop_totl.csv", index=False)
    _state.configure(
        teamsRawData=str(tmp_path),
        teamsRawDataCanonical=str(tmp_path),
        dw_apis_allowed=False,
    )
    yield tmp_path


def test_latest_year_per_country(cached_state):
    out = dw_pop(source="wb", verbose=False)
    assert list(out.columns) == ["REF_AREA", "TIME_PERIOD", "OBS_VALUE"]
    # Three countries with valid rows; bogus XXX has NA OBS_VALUE -> dropped.
    assert len(out) == 3
    assert (out["TIME_PERIOD"] == 2023).all()
    assert set(out["REF_AREA"]) == {"BFA", "MLI", "NER"}


def test_year_filter(cached_state):
    out = dw_pop(source="wb", year=2022, verbose=False)
    assert len(out) == 3
    assert (out["TIME_PERIOD"] == 2022).all()


def test_countries_filter(cached_state):
    out = dw_pop(source="wb", countries=["BFA", "MLI"], verbose=False)
    assert set(out["REF_AREA"]) == {"BFA", "MLI"}


def test_scalar_country_filter(cached_state):
    out = dw_pop(source="wb", countries="NER", verbose=False)
    assert set(out["REF_AREA"]) == {"NER"}


def test_sorted_by_ref_area_then_time(cached_state):
    out = dw_pop(source="wb", year=[2021, 2022, 2023], verbose=False)
    # 3 countries x 3 years = 9 rows.
    assert len(out) == 9
    assert list(out["REF_AREA"]) == sorted(out["REF_AREA"])


def test_reviewer_mode_empty_cache_raises(tmp_path):
    _state.configure(
        teamsRawData=str(tmp_path),
        teamsRawDataCanonical=str(tmp_path),
        dw_apis_allowed=False,
        dw_mode="reviewer",
    )
    with pytest.raises(PermissionError):
        dw_pop(source="wb", fetch_key="never_cached_pop_key", verbose=False)


# ---- Lined up with r/tests/testthat/test-dw_pop.R (QA revisit,
# apis-aggregation-vendoring gaps 26, 50-52, 71) ----

import importlib  # noqa: E402

import numpy as np  # noqa: E402

_pop_module = importlib.import_module("cso_toolkit.dw_pop")


def _cache(tmp_path: Path, text: str) -> None:
    """Write the cache as CSV text, so R and Python read the same bytes."""
    cache_dir = tmp_path / "_apis" / "wb"
    cache_dir.mkdir(parents=True, exist_ok=True)
    (cache_dir / "wb_population_sp_pop_totl.csv").write_bytes(text.encode("utf-8"))
    _state.configure(teamsRawData=str(tmp_path), teamsRawDataCanonical=str(tmp_path),
                     dw_apis_allowed=False)


def test_rows_by_country_then_year_whatever_the_cache_order(tmp_path):
    _cache(tmp_path, "iso3c,date,value\nMLI,2023,3\nBFA,2022,2\nMLI,2021,4\nBFA,2021,1\n")
    out = dw_pop(source="wb", year=[2021, 2022, 2023], verbose=False)
    assert out["REF_AREA"].tolist() == ["BFA", "BFA", "MLI", "MLI"]
    assert out["TIME_PERIOD"].tolist() == [2021, 2022, 2021, 2023]
    assert out["OBS_VALUE"].tolist() == [1.0, 2.0, 4.0, 3.0]
    assert list(out.index) == [0, 1, 2, 3]


def test_countries_or_years_given_as_an_array_or_series(tmp_path):
    _cache(tmp_path, "iso3c,date,value\nBFA,2022,2\nMLI,2023,3\nNER,2023,5\n")
    out = dw_pop(source="wb", countries=pd.Series(["MLI", "NER"]), year=np.array([2023]), verbose=False)
    assert out["REF_AREA"].tolist() == ["MLI", "NER"]
    out = dw_pop(source="wb", countries=np.array(["BFA"]), year=(2022,), verbose=False)
    assert out["REF_AREA"].tolist() == ["BFA"]


def test_a_row_with_a_blank_country_or_a_non_numeric_year_or_value_is_dropped(tmp_path):
    _cache(tmp_path, "iso3c,date,value\nBFA,2023,2\n,2023,999\nMLI,20x3,3\nNER,2023,n/a\n")
    assert dw_pop(source="wb", verbose=False)["REF_AREA"].tolist() == ["BFA"]


def test_a_value_column_named_after_the_indicator_and_iso2c_codes_are_read(tmp_path):
    _cache(tmp_path, "iso3c,date,SP.POP.TOTL\nBFA,2023,2\n")
    assert dw_pop(source="wb", verbose=False)["OBS_VALUE"].tolist() == [2.0]
    _cache(tmp_path, "iso2c,date,value\nBF,2023,2\n")
    assert dw_pop(source="wb", verbose=False)["REF_AREA"].tolist() == ["BF"]


def test_an_unexpected_cache_shape_is_refused_with_the_envelope(tmp_path):
    _cache(tmp_path, "a,b\n1,2\n")
    with pytest.raises(RuntimeError, match=r"^\[cso_toolkit\.dw_pop\] Unexpected .*missing one of "
                                           r"\(iso, date, value\) columns") as err:
        dw_pop(source="wb", verbose=False)
    assert "Got columns: a, b" in str(err.value)


def test_overwrite_indicator_and_fetch_key_reach_dw_api_fetch(monkeypatch):
    seen = {}

    def fake(**kw):
        seen.update(kw)
        return pd.DataFrame({"iso3c": ["BFA"], "date": [2023], "SP.DYN.LE00.IN": [61.0]})

    monkeypatch.setattr(_pop_module, "dw_api_fetch", fake)
    out = dw_pop(source="wb", indicator="SP.DYN.LE00.IN", overwrite=True, fetch_key="k", verbose=False)
    assert {k: seen[k] for k in ("api", "fetch_key", "overwrite", "indicator")} == \
        {"api": "wb", "fetch_key": "k", "overwrite": True, "indicator": "SP.DYN.LE00.IN"}
    assert out["OBS_VALUE"].tolist() == [61.0]
