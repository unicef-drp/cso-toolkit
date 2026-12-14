"""dw_apply_time_window: each country's latest year if it falls in the window
(bounds inclusive, the first of tied rows), exempt countries kept whatever
their year, excluded countries dropped, and every user column kept.
Mirrors r/tests/testthat/test-apply_time_window.R (QA revisit,
apis-aggregation-vendoring gaps 8 and 9), where the example is explained.
"""

from __future__ import annotations

import pandas as pd

from cso_toolkit import dw_apply_time_window


def _example() -> pd.DataFrame:
    return pd.DataFrame({
        "REF_AREA": ["AAA", "AAA", "BBB", "BBB", "CCC", "DDD", "EEE", "FFF", "FFF", "GGG"],
        "TIME_PERIOD": [2015, 2019, 2018, 2021, 2013, 2019, 2016, 2020, 2020, 2015],
        "OBS_VALUE": [1, 2, 3, 4, 5, 6, 7, 8, 9, 10],
        "_note": list("abcdefghij"),
        ".note": list("ABCDEFGHIJ"),
    })


def _tw(d=None, **kw) -> pd.DataFrame:
    kw.setdefault("exemptions", ["CCC"])
    kw.setdefault("exclusions", ["DDD"])
    out = dw_apply_time_window(_example() if d is None else d,
                            start_year=2016, end_year=2020, **kw)
    return out.sort_values(list(out.columns)[0], kind="stable").reset_index(drop=True)


def test_latest_in_window_exempt_kept_excluded_dropped_ties_keep_first():
    out = _tw()
    assert out["REF_AREA"].tolist() == ["AAA", "CCC", "EEE", "FFF"]
    assert out["TIME_PERIOD"].tolist() == [2019, 2013, 2016, 2020]
    assert out["OBS_VALUE"].tolist() == [2, 5, 7, 8]


def test_every_user_column_is_kept_and_no_helper_column_added():
    out = _tw()
    assert list(out.columns) == list(_example().columns)
    assert out["_note"].tolist() == ["b", "e", "g", "h"]
    assert out[".note"].tolist() == ["B", "E", "G", "H"]


def test_other_column_names_and_years_as_text():
    d = _example().rename(columns={"REF_AREA": "iso3", "TIME_PERIOD": "year"})
    d["year"] = d["year"].astype(str)
    out = _tw(d, country_col="iso3", time_col="year")
    assert out["iso3"].tolist() == ["AAA", "CCC", "EEE", "FFF"]
    assert out["OBS_VALUE"].tolist() == [2, 5, 7, 8]


def test_without_exemptions_an_out_of_window_country_is_dropped():
    out = dw_apply_time_window(_example(), start_year=2016, end_year=2020)
    assert sorted(out["REF_AREA"].unique()) == ["AAA", "DDD", "EEE", "FFF"]


# Fractional and non-numeric years (decided 2026-12-05: Python follows R).
# The window test uses the year rounded down; the ranking uses the year as
# given, so 2019.8 beats 2019.2.  A year that is not a number ranks last,
# and an exempt country whose only year is not a number is kept.


def test_fractional_years_rounded_down_for_the_window_ranked_as_given():
    d = pd.DataFrame({"REF_AREA": ["HHH", "HHH", "III", "JJJ"],
                      "TIME_PERIOD": [2019.2, 2019.8, 2015.9, 2020.5],
                      "OBS_VALUE": [1, 2, 3, 4]})
    out = dw_apply_time_window(d, start_year=2016, end_year=2020)
    assert out["REF_AREA"].tolist() == ["HHH", "JJJ"]
    assert out["TIME_PERIOD"].tolist() == [2019.8, 2020.5]


def test_a_year_that_is_not_a_number_ranks_last_an_exempt_country_keeps_it():
    d = pd.DataFrame({"REF_AREA": ["AAA", "KKK", "LLL", "MMM", "MMM"],
                      "TIME_PERIOD": ["2019", "unknown", "unknown", "2018", "unknown"],
                      "OBS_VALUE": [1, 2, 3, 4, 5]})
    out = dw_apply_time_window(d, start_year=2016, end_year=2020, exemptions=["KKK"])
    out = out.sort_values("REF_AREA", kind="stable")
    assert out["REF_AREA"].tolist() == ["AAA", "KKK", "MMM"]
    assert out["OBS_VALUE"].tolist() == [1, 2, 4]
