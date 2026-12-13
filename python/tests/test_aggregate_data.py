"""dw_aggregate_data (v1): values by group and for the world, rows without a
group dropped, every by column set to World, and the refusals.  Mirrors
r/tests/testthat/test-aggregate_data.R (QA revisit,
apis-aggregation-vendoring gaps 38 and 39).
"""

from __future__ import annotations

import numpy as np
import pandas as pd
import pytest

from cso_toolkit import dw_aggregate_data


def test_means_weighted_means_and_coverage_by_group_and_for_the_world():
    x = pd.DataFrame({"REF_AREA": ["AAA", "BBB", "CCC", "DDD", "EEE"],
                      "Region_Code": ["R1", "R1", "R1", "R2", "R2"],
                      "value": [10, 20, np.nan, 5, 8], "weight": [1, 3, 2, 2, 4]})
    m = dw_aggregate_data(x, "value", "weight", ["Region_Code"], method="mean",
                       pop_coverage=True, country_coverage=True)
    w = dw_aggregate_data(x, "value", "weight", ["Region_Code"], method="weighted_mean")
    assert m["Region_Code"].tolist() == ["R1", "R2", "World"]
    assert m["Aggregate"].tolist() == pytest.approx([15, 6.5, 10.75])
    assert m["Pop_Covered"].tolist() == pytest.approx([4 / 6, 1, 10 / 12])
    assert m["Country_Coverage"].tolist() == [2, 2, 4]
    assert w["Aggregate"].tolist() == pytest.approx([17.5, 7, 11.2])
    assert list(w.columns) == ["Region_Code", "Aggregate"]


def test_rows_without_a_group_are_dropped_and_every_by_column_is_world():
    x = pd.DataFrame({"REF_AREA": ["AAA", "BBB", "CCC", "DDD"],
                      "region": ["R1", "R1", "R2", None], "income": ["L", "H", "L", "L"],
                      "value": [10, 20, 30, 99], "weight": [1, 1, 1, 1]})
    out = dw_aggregate_data(x, "value", "weight", ["region", "income"], method="mean")
    assert out["region"].tolist() == ["R1", "R1", "R2", "World"]
    assert out["income"].tolist() == ["H", "L", "L", "World"]
    assert out["Aggregate"].tolist() == pytest.approx([20, 10, 30, 20])


def test_an_unknown_method_or_a_missing_column_is_refused_with_the_envelope():
    x = pd.DataFrame({"g": ["a", "b"], "value": [1, 2], "weight": [1, 1]})
    with pytest.raises(ValueError, match="`method` must be 'mean' or 'weighted_mean'") as err:
        dw_aggregate_data(x, "value", "weight", ["g"], method="median")
    assert str(err.value).startswith("[cso_toolkit.dw_aggregate_data]")
    with pytest.raises(KeyError, match=r"Missing required column\(s\): nope") as err:
        dw_aggregate_data(x, "nope", "weight", ["g"])
    assert err.value.args[0].startswith("[cso_toolkit.dw_aggregate_data]")


def test_a_row_whose_weight_is_na_is_left_out_of_the_weighted_mean():
    # R follows this since 2026-12-05 (it gave NA); see the R twin.
    x = pd.DataFrame({"REF_AREA": ["A", "B", "C"], "region": ["R1", "R1", "R2"],
                      "value": [5, 8, 20], "weight": [2, np.nan, 2]})
    out = dw_aggregate_data(x, "value", "weight", ["region"], method="weighted_mean")
    assert out["region"].tolist() == ["R1", "R2", "World"]
    assert out["Aggregate"].tolist() == pytest.approx([5, 20, 12.5])


def test_reg_403_by_may_be_one_column_name_and_the_coverage_count_is_an_integer():
    # A string `by` was iterated character by character, and the count came
    # back as a float; R takes a length-one vector and returns an integer (#403).
    df = pd.DataFrame({"region": ["N", "N", "S"], "value": [1.0, np.nan, 3.0],
                       "weight": [1, 1, 1]})
    out = dw_aggregate_data(df, value="value", weight="weight", by="region",
                            country_coverage=True)
    pd.testing.assert_frame_equal(
        out, dw_aggregate_data(df, value="value", weight="weight", by=["region"],
                               country_coverage=True))
    assert out["Country_Coverage"].dtype == np.int64
    assert out["Country_Coverage"].tolist() == [1, 1, 2]
