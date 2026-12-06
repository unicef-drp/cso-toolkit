"""dw_nestweight: redistribution within each stratum, the zeros, the only
mask, unit weights and the refusals.  Mirrors r/tests/testthat/
test-dw_nestweight.R (QA revisit, apis-aggregation-vendoring gaps 22-25,
53), where the example's arithmetic is written out.
"""

from __future__ import annotations

import warnings

import numpy as np
import pandas as pd
import pytest

from cso_toolkit import dw_nestweight


def _example() -> pd.DataFrame:
    return pd.DataFrame({
        "s": ["A", "A", "A", "B", "B", "C", None, "A"],
        "v": [1, np.nan, 0, 1, np.nan, np.nan, 1, 2],
        "w": [10, 20, 30, 40, 60, 5, 7, np.nan],
    })


def _nw(**kw) -> pd.DataFrame:
    with warnings.catch_warnings():
        warnings.simplefilter("ignore")
        return dw_nestweight(_example(), value="v", by="s", verbose=False, **kw)


def _envelope(exc):
    msg = exc.args[0] if exc.args else str(exc)
    assert msg.startswith("[cso_toolkit.dw_nestweight]") and "Fix:" in msg


def test_redistributes_within_each_stratum_zeroing_what_it_cannot_use():
    out = _nw(weight="w")
    assert out["weight_adj"].tolist() == pytest.approx([15, 0, 45, 100, 0, 0, 0, 0])
    assert list(out.columns) == ["s", "v", "w", "weight_adj"]
    pd.testing.assert_frame_equal(out[["s", "v", "w"]], _example())


def test_stratum_totals_are_kept_where_a_row_is_observed():
    out = _nw(weight="w")
    d = _example()
    for s in ("A", "B"):
        assert out.loc[d["s"] == s, "weight_adj"].sum() == pytest.approx(d.loc[d["s"] == s, "w"].sum())


def test_an_na_stratum_warns_with_the_envelope():
    with pytest.warns(UserWarning) as rec:
        dw_nestweight(_example(), value="v", by="s", weight="w", verbose=False)
    msgs = [str(r.message) for r in rec]
    assert any(m.startswith("[cso_toolkit.dw_nestweight]")
               and "`s` has 1 NA stratum value(s); those rows get weight 0." in m for m in msgs)


def test_unit_weights_without_weight_and_new_weight():
    out = _nw(new_weight="w2")
    assert "weight_adj" not in out.columns
    assert out["w2"].tolist() == pytest.approx([4 / 3, 0, 4 / 3, 2, 0, 0, 0, 4 / 3])


def test_the_only_mask_narrows_the_rows_that_take_the_weight():
    only = pd.Series([True, True, False, True, True, True, True, True])
    out = _nw(weight="w", only=only)
    assert out["weight_adj"].tolist() == pytest.approx([60, 0, 0, 100, 0, 0, 0, 0])


def test_refusals():
    for bad in (pd.Series([True]), pd.Series([1] * 8)):
        with pytest.raises(ValueError, match="`only` must be a boolean") as err:
            _nw(weight="w", only=bad)
        _envelope(err.value)
    with pytest.raises(TypeError, match="must be a pandas DataFrame") as err:
        dw_nestweight({"v": [1]}, value="v", by="s")
    _envelope(err.value)
    d = _example()
    d["w"] = d["w"].astype(str)
    with pytest.raises(TypeError, match="is not numeric") as err:
        dw_nestweight(d, value="v", by="s", weight="w", verbose=False)
    _envelope(err.value)
    for kw in ({"value": "nope", "by": "s"}, {"value": "v", "by": "nope"},
               {"value": "v", "by": "s", "weight": "nope"}):
        with pytest.raises(KeyError, match="'nope'") as err:
            dw_nestweight(_example(), verbose=False, **kw)
        _envelope(err.value)
