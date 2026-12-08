"""dw_compare on an empty or missing side follows R (step 4, decision 6,
docs/qa-audit-2026-12-05/decisions.md; audit gap 12): an empty side warns, a
missing or unreadable reference is a first deposit (warned, every current
row added), and both sides absent stops. Python compared an empty side
silently and raised from dw_use on a missing reference. Mirror of
r/tests/testthat/test-dw_io-compare-degenerate.R.
"""

from __future__ import annotations

import warnings

import pandas as pd
import pytest

import cso_toolkit as m

ROWS = pd.DataFrame({"REF_AREA": ["AGO", "BFA"], "OBS_VALUE": [1.0, 2.0]})


def _counts(res) -> tuple:
    s = res["summary"].iloc[0]
    return int(s["added"]), int(s["removed"])


def test_an_empty_reference_warns_and_every_row_is_added():
    with pytest.warns(UserWarning, match=r"`reference` is empty"):
        res = m.dw_compare(ROWS, ROWS.iloc[0:0], by=["REF_AREA"])
    assert _counts(res) == (2, 0)


def test_an_empty_current_warns_and_every_row_is_removed():
    with pytest.warns(UserWarning, match=r"`current` is empty"):
        res = m.dw_compare(ROWS.iloc[0:0], ROWS, by=["REF_AREA"])
    assert _counts(res) == (0, 2)


def test_a_missing_reference_path_is_a_first_deposit(tmp_path):
    missing = tmp_path / "no_such_reference.csv"
    with pytest.warns(UserWarning) as rec:
        res = m.dw_compare(ROWS, str(missing), by=["REF_AREA"])
    msgs = [str(w.message) for w in rec]
    hit = [s for s in msgs if s.startswith("[cso_toolkit.dw_compare] `reference` is empty")]
    assert hit, msgs
    assert "first deposit" in hit[0] and "unreadable" in hit[0] and "Fix:" in hit[0]
    assert _counts(res) == (2, 0)


def test_a_missing_current_path_still_stops_with_dw_uses_envelope(tmp_path):
    # #320: only a missing *reference* is a first deposit. A missing current
    # file is an error in the pipeline, not an empty side.
    missing = tmp_path / "no_such_current.csv"
    with pytest.raises(FileNotFoundError) as err:
        m.dw_compare(str(missing), ROWS, by=["REF_AREA"])
    msg = str(err.value)
    assert msg.startswith("[cso_toolkit.dw_use] ") and "Fix:" in msg
    assert "no_such_current.csv" in msg


def test_a_none_side_is_empty_and_both_none_stops():
    with pytest.warns(UserWarning, match=r"`current` is empty"):
        res = m.dw_compare(None, ROWS, by=["REF_AREA"])
    assert _counts(res) == (0, 2)
    with pytest.raises(ValueError) as err:
        m.dw_compare(None, None, by=["REF_AREA"])
    msg = str(err.value)
    assert msg.startswith("[cso_toolkit.dw_compare] ") and "Fix:" in msg
    assert "both `current` and `reference` are empty" in msg


def test_no_warning_on_a_normal_comparison():
    ref = pd.DataFrame({"REF_AREA": ["AGO", "BFA"], "OBS_VALUE": [1.0, 9.0]})
    with warnings.catch_warnings():
        warnings.simplefilter("error", UserWarning)
        res = m.dw_compare(ROWS, ref, by=["REF_AREA"], numeric_value_cols=["OBS_VALUE"])
    assert int(res["summary"]["changed"].iloc[0]) == 1


def test_a_side_with_no_columns_is_treated_like_none():
    # Review of #314: only a None side took the other side's columns, so
    # pd.DataFrame() warned "empty" and then raised on "no `by` column".
    with pytest.warns(UserWarning, match=r"`reference` is empty"):
        res = m.dw_compare(ROWS, pd.DataFrame(), by=["REF_AREA"])
    assert _counts(res) == (2, 0)
    with pytest.warns(UserWarning, match=r"`current` is empty"):
        res = m.dw_compare(pd.DataFrame(), ROWS, by=["REF_AREA"])
    assert _counts(res) == (0, 2)
    with pytest.raises(ValueError, match="both `current` and `reference` are empty"):
        m.dw_compare(pd.DataFrame(), None, by=["REF_AREA"])
