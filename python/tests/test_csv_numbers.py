"""The numbers dw_save() writes to a CSV, and the columns dw_compare() takes as
numbers when none is named: the same rules as R and Stata."""
from __future__ import annotations

import csv
import datetime as dt

import cso_toolkit as m
import numpy as np
import pandas as pd
import pytest
from cso_toolkit.dw_io import _write_csv


def csv_of(tmp_path, x, **kw):
    f = tmp_path / "x.csv"
    _write_csv(x, str(f), **kw)
    return f.read_bytes().decode("utf-8").split("\n")[:-1]


def test_a_number_has_15_digits_and_no_needless_point_or_exponent(tmp_path):
    v = [2.0, 1e5, 999999999999999.0, 1e15, -1.5, 1 / 3, 1e-3, 1e-4, 1.5e-5, 1e-5, 1e-7, -0.0, None]
    assert csv_of(tmp_path, pd.DataFrame({"v": v})) == [
        "v", "2", "100000", "999999999999999", "1e+15", "-1.5", "0.333333333333333", "0.001", "0.0001",
        "0.000015", "0.00001", "1e-07", "0", '""']


def test_types_that_hold_missing_or_short_numbers(tmp_path):
    x = pd.DataFrame({"f": np.array([2.1, 2, 1e5], dtype="float32"),
                      "n": pd.array([1.0, None, 2e5], dtype="Float64"),
                      "i": pd.array([1, None, 100000], dtype="Int64")})
    before = x.copy()
    assert csv_of(tmp_path, x) == ["f,n,i", "2.1,1,1", "2,,", "100000,200000,100000"]
    pd.testing.assert_frame_equal(x, before)


def test_other_columns_and_the_callers_own_settings_are_left_as_they_are(tmp_path):
    x = pd.DataFrame({"d": [dt.date(2026, 1, 2)], "i": [100000], "s": ["1e5"], "b": [True]})
    assert csv_of(tmp_path, x) == ["d,i,s,b", "2026-01-02,100000,1e5,True"]
    y = pd.DataFrame({"v": [1.5]})
    assert csv_of(tmp_path, y, float_format="%.3f") == ["v", "1.500"]
    assert csv_of(tmp_path, y, decimal=",", sep=";") == ["v", "1,5"]
    assert csv_of(tmp_path, y.assign(s="a"), quoting=csv.QUOTE_NONNUMERIC) == ['"v","s"', '1.5,"a"']


@pytest.mark.parametrize("cur, ref, kw, changed", [
    ([1, 2, 3 + 1e-10], [1, 2, 3], {}, 0),
    ([1, 2, 3.1], [1, 2, 3], {}, 1),
    ([1, 2, 3 + 1e-10], [1, 2, 3], {"numeric_value_cols": []}, 1),
    (["1", "2", "3.0000000001"], [1, 2, 3], {}, 1),              # text on one side
    ([1, None, 3], [None, None, None], {}, 2),                   # no value on one side
    ([np.inf, -np.inf, 1], [np.inf, np.inf, 1], {}, 1),
    ([True, False, None], [True, True, None], {}, 1),
])
def test_dw_compare_takes_the_columns_that_hold_numbers_as_numbers(cur, ref, kw, changed):
    k = [1, 2, 3]
    r = m.dw_compare(pd.DataFrame({"k": k, "v": cur}), pd.DataFrame({"k": k, "v": ref}), by=["k"], **kw)
    assert int(r["summary"].iloc[0]["changed"]) == changed
