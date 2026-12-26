"""dw_apply_time_window: each country's latest year if it falls in the window
(bounds inclusive, the first of tied rows), exempt countries kept whatever
their year, excluded countries dropped, and every user column kept.
Mirrors r/tests/testthat/test-apply_time_window.R (QA revisit,
apis-aggregation-vendoring gaps 8 and 9), where the example is explained.
"""

from __future__ import annotations

import warnings

import pandas as pd
import pytest

from cso_toolkit import dw_apply_time_window

# FFF's two 2020 rows tie, so data order picks the kept row: a warning (#456)
TIE = "more than one row in their latest year"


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
    with pytest.warns(UserWarning, match=TIE):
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
    with pytest.warns(UserWarning, match=TIE):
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


# by: one row per series, and the warning (#456).  Several series per
# country: indicators X and Y, each with its own latest year, and BBB's X by
# sex, a female and a male row in 2017 and in 2022.  Window 2015-2023.  The
# same rows as conformance/fixtures/time_window_by_input.csv.


def _by_example() -> pd.DataFrame:
    return pd.DataFrame({
        "REF_AREA": ["AAA", "AAA", "AAA", "AAA", "BBB", "BBB", "BBB", "BBB", "BBB", "CCC", "CCC"],
        "INDICATOR": ["X", "X", "Y", "Y", "X", "X", "X", "X", "Y", "X", "X"],
        "SEX": ["_T", "_T", "_T", "_T", "F", "M", "F", "M", "_T", "_T", "_T"],
        "TIME_PERIOD": [2018, 2021, 2019, 2020, 2017, 2017, 2022, 2022, 2012, 2024, 2016],
        "OBS_VALUE": list(range(1, 12)),
    })


def _tw_warnings(d, **kw):
    """The call's result and the toolkit warnings it gives."""
    with warnings.catch_warnings(record=True) as caught:
        warnings.simplefilter("always")
        out = dw_apply_time_window(d, **kw)
    return out, [str(w.message) for w in caught if "[cso_toolkit." in str(w.message)]


def _rows(out):
    return [" ".join(str(v) for v in r) for r in
            out[["REF_AREA", "INDICATOR", "SEX", "TIME_PERIOD"]].itertuples(index=False)]


def test_issue_example_by_keeps_the_latest_year_of_each_indicator():
    d = pd.DataFrame({"REF_AREA": ["AAA"] * 4, "INDICATOR": ["X", "X", "Y", "Y"],
                      "TIME_PERIOD": [2018, 2021, 2019, 2020], "OBS_VALUE": [1, 2, 3, 4]})
    out, w = _tw_warnings(d, start_year=2015, end_year=2023, by="INDICATOR")
    assert w == [] and out["OBS_VALUE"].tolist() == [2, 4]
    # Without by, Y was dropped with no message; now a warning says so
    out, w = _tw_warnings(d, start_year=2015, end_year=2023)
    assert out["OBS_VALUE"].tolist() == [2]
    assert len(w) == 1 and "1 group(s) hold more than one INDICATOR (for example AAA)" in w[0]


def test_by_indicator_and_sex_one_row_per_series_in_data_order_no_warning():
    out, w = _tw_warnings(_by_example(), start_year=2015, end_year=2023, by=["INDICATOR", "SEX"])
    assert w == []
    assert list(out.columns) == list(_by_example().columns)
    assert _rows(out) == ["AAA X _T 2021", "AAA Y _T 2020", "BBB X F 2022", "BBB X M 2022"]


def test_one_warning_per_call_naming_each_signal_and_an_example_group():
    out, w = _tw_warnings(_by_example(), start_year=2015, end_year=2023)
    assert out["OBS_VALUE"].tolist() == [2, 7]
    assert len(w) == 1
    for piece in ("Only one row is kept per REF_AREA,",
                  "2 group(s) hold more than one INDICATOR (for example AAA)",
                  "1 kept group(s) have more than one row in their latest year",
                  "(for example BBB)", "Fix: name the columns"):
        assert piece in w[0], piece
    # by INDICATOR leaves BBB's 2022 female and male rows tied
    out, w = _tw_warnings(_by_example(), start_year=2015, end_year=2023, by="INDICATOR")
    assert out["OBS_VALUE"].tolist() == [2, 4, 7]
    assert len(w) == 1
    assert "per combination of REF_AREA, INDICATOR," in w[0] and "(for example BBB/X)" in w[0]
    assert "more than one INDICATOR" not in w[0]


def test_exemptions_and_exclusions_still_apply_by_country():
    out, w = _tw_warnings(_by_example(), start_year=2015, end_year=2023,
                          by=["INDICATOR", "SEX"], exemptions=["CCC"], exclusions=["AAA"])
    assert w == []
    assert _rows(out) == ["BBB X F 2022", "BBB X M 2022", "CCC X _T 2024"]


def test_a_tie_in_a_dropped_group_or_no_indicator_column_gives_no_warning():
    d = pd.DataFrame({"REF_AREA": ["AAA", "ZZZ", "ZZZ"], "TIME_PERIOD": [2019, 2010, 2010],
                      "OBS_VALUE": [1, 2, 3]})
    out, w = _tw_warnings(d, start_year=2015, end_year=2023)
    assert w == [] and out["REF_AREA"].tolist() == ["AAA"]
    # An exempt country keeps its tied latest year, so that tie is reported
    with pytest.warns(UserWarning, match=TIE):
        dw_apply_time_window(d, start_year=2015, end_year=2023, exemptions=["ZZZ"])


def test_a_missing_by_value_is_a_group_of_its_own_and_the_country_in_by_is_ignored():
    d = pd.DataFrame({"REF_AREA": ["AAA"] * 3, "INDICATOR": ["X"] * 3, "SEX": [None, "F", None],
                      "TIME_PERIOD": [2019, 2020, 2018], "OBS_VALUE": [1, 2, 3]})
    out, w = _tw_warnings(d, start_year=2015, end_year=2023, by=["REF_AREA", "SEX"])
    assert w == [] and out["OBS_VALUE"].tolist() == [1, 2]


def test_a_missing_country_is_a_group_of_its_own_as_in_r_and_stata():
    d = pd.DataFrame({"REF_AREA": ["AAA", None, None], "TIME_PERIOD": [2019, 2018, 2020],
                      "OBS_VALUE": [1, 2, 3]})
    out, w = _tw_warnings(d, start_year=2015, end_year=2023)
    assert w == [] and out["OBS_VALUE"].tolist() == [1, 3]


def test_by_refuses_a_column_that_is_not_there_and_the_time_column():
    with pytest.raises(KeyError, match="'NOPE' \\(passed as `by`\\) not found in data"):
        dw_apply_time_window(_by_example(), start_year=2015, end_year=2023, by="NOPE")
    with pytest.raises(ValueError, match="cannot also be groups"):
        dw_apply_time_window(_by_example(), start_year=2015, end_year=2023,
                             by=["INDICATOR", "TIME_PERIOD"])
    with pytest.raises(KeyError, match="'iso3' \\(passed as `country_col`\\) not found in data"):
        dw_apply_time_window(_by_example(), country_col="iso3", start_year=2015, end_year=2023)
