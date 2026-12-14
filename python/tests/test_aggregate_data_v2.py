"""dw_aggregate_data_v2: every method's value, the coverage columns, the
threshold, the output flags and the refusals, against one hand-computed
example.  Mirrors r/tests/testthat/test-aggregate_data_v2.R (QA revisit,
apis-aggregation-vendoring gaps 19-21, 32-37); the arithmetic is written
out there.
"""

from __future__ import annotations

import math

import numpy as np
import pandas as pd
import pytest

from cso_toolkit import dw_aggregate_data_v2, dw_generate_agg_footnote
from cso_test_helpers import assert_envelope


def _example() -> pd.DataFrame:
    return pd.DataFrame({
        "REF_AREA": ["A", "B", "C", "D", "E", "F"],
        "region": ["R1", "R1", "R1", "R2", "R2", None],
        "value": [10, 20, np.nan, 50, 30, 99],
        "pop": [100, 300, 100, 200, 200, 1000],
    })


def _agg(**kw) -> pd.DataFrame:
    return dw_aggregate_data_v2(_example(), "value", "pop", ["region"], **kw)


def _row(out, g):
    return out[out["region"] == g].iloc[0]


WANT = {
    "mean": [15, 40, 27.5],
    "weighted_mean": [17.5, 40, 28.75],
    "sum": [6, 20, 110 / 900 * 100],
    "total": [30, 80, 110],
    "proportion": [17.5, 40, 28.75],
}


@pytest.mark.parametrize("method", list(WANT))
def test_each_method_gives_the_hand_computed_value(method):
    out = _agg(method=method)
    assert out["region"].tolist() == ["R1", "R2", "WORLD"]
    assert out["Aggregate"].tolist() == pytest.approx(WANT[method], rel=1e-12)


def test_the_coverage_and_population_columns():
    out = _agg(method="proportion", total_population=True, number_affected=True)
    assert list(out.columns) == ["region", "Aggregate", "Pop_Covered",
                                 "Country_Coverage", "Total_Countries",
                                 "Total_Population", "Data_Population",
                                 "Number_Affected"]
    assert out["Pop_Covered"].tolist() == pytest.approx([0.8, 1, 800 / 900], rel=1e-12)
    assert out["Country_Coverage"].tolist() == [2, 2, 4]
    assert out["Total_Countries"].tolist() == [3, 2, 5]
    assert out["Total_Population"].tolist() == [500, 400, 900]
    assert out["Data_Population"].tolist() == [400, 400, 800]
    assert out["Number_Affected"].tolist() == pytest.approx([70, 160, 230])


def test_a_threshold_blanks_groups_and_the_world_row_below_it():
    out = _agg(coverage_threshold=0.9)
    assert math.isnan(_row(out, "R1")["Aggregate"])
    assert _row(out, "R2")["Aggregate"] == 40
    assert math.isnan(_row(out, "WORLD")["Aggregate"])
    out = _agg(coverage_threshold=0.85)
    assert math.isnan(_row(out, "R1")["Aggregate"])
    assert _row(out, "WORLD")["Aggregate"] == pytest.approx(28.75)
    out = _agg(method="total", coverage_threshold=0.9)
    assert out["Aggregate"].isna().tolist() == [True, False, True]


def test_total_of_a_group_with_no_values_is_zero():
    d = pd.concat([_example(), pd.DataFrame(
        {"REF_AREA": ["G"], "region": ["R3"], "value": [np.nan], "pop": [50]})],
        ignore_index=True)
    out = dw_aggregate_data_v2(d, "value", "pop", ["region"], method="total")
    assert _row(out, "R3")["Aggregate"] == 0


def test_global_false_and_the_column_flags():
    assert _agg(global_=False)["region"].tolist() == ["R1", "R2"]
    assert list(_agg(pop_coverage=False, country_coverage=False).columns) == ["region", "Aggregate"]
    assert "Number_Affected" not in _agg(method="mean", number_affected=True).columns
    assert _agg(global_label="Global")["region"].tolist()[2] == "Global"


def test_without_the_country_id_column_it_warns_and_counts_rows():
    d = _example().drop(columns=["REF_AREA"])
    with pytest.warns(UserWarning, match="`country_id` column 'REF_AREA' not found"):
        out = dw_aggregate_data_v2(d, "value", "pop", ["region"])
    assert out["Country_Coverage"].tolist() == [3, 2, 5]
    assert out["Total_Countries"].tolist() == [3, 2, 5]


def _envelope(exc):
    return assert_envelope(exc, "dw_aggregate_data_v2")


def test_refusals_carry_the_envelope():
    with pytest.raises(KeyError, match=r"Missing required column\(s\): nope") as err:
        dw_aggregate_data_v2(_example(), "nope", "pop", ["region"])
    _envelope(err.value)
    for t in (-0.1, 1.5):
        with pytest.raises(ValueError, match="must be between 0 and 1") as err:
            _agg(coverage_threshold=t)
        _envelope(err.value)
    with pytest.raises(ValueError, match="`method` must be one of") as err:
        _agg(method="count")
    _envelope(err.value)
    assert "'count'" in str(err.value)


def test_a_row_whose_weight_is_na_is_left_out_of_the_weighted_mean():
    # R follows this since 2026-12-05 (it gave NA); see the R twin.
    x = pd.DataFrame({"REF_AREA": ["A", "B", "C"], "region": ["R1", "R1", "R2"],
                      "value": [5, 8, 20], "pop": [2, np.nan, 2]})
    out = dw_aggregate_data_v2(x, "value", "pop", ["region"], method="weighted_mean")
    assert out["region"].tolist() == ["R1", "R2", "WORLD"]
    assert out["Aggregate"].tolist() == pytest.approx([5, 20, 12.5])


def test_reg_403_the_country_counts_are_integers_and_read_as_such_in_the_footnote():
    # groupby().apply() returned the counts as floats, so a footnote built
    # from them read "2.0/3.0 countries"; R returns integers (#403).
    out = _agg()
    assert out["Country_Coverage"].dtype == np.int64
    assert out["Total_Countries"].dtype == np.int64
    world = out[out["region"] == "WORLD"].iloc[0]
    note = dw_generate_agg_footnote(world["Country_Coverage"], world["Total_Countries"],
                                    world["Pop_Covered"])
    assert note.startswith(f"{int(world['Country_Coverage'])}/{int(world['Total_Countries'])} countries")


def test_reg_403_by_may_be_one_column_name_as_a_string():
    pd.testing.assert_frame_equal(
        dw_aggregate_data_v2(_example(), "value", "pop", "region"), _agg())
