"""dw_compare on an empty or missing side follows R (step 4, decision 6,
docs/qa-audit-2026-12-05/decisions.md; audit gap 12): an empty side warns, a
missing reference is a first deposit (warned, every current row added), and
both sides absent stops. A reference file that exists but cannot be read
stops too (#320). Python compared an empty side
silently and raised from dw_use on a missing reference. Mirror of
r/tests/testthat/test-dw_io-compare-degenerate.R.
"""

from __future__ import annotations

import warnings

import pandas as pd
import pytest

import cso_toolkit as m
from cso_test_helpers import assert_envelope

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
    hit = [s for s in msgs if s.startswith("[cso_toolkit.dw_compare] COMPARE_REFERENCE_EMPTY: `reference` is empty")]
    assert hit, msgs
    assert "first deposit" in hit[0] and "(no file: [cso_toolkit.dw_use] File not found" in hit[0]
    assert "Fix:" in hit[0]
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


def test_reg_399_float_columns_match_integer_and_text_columns(tmp_path):
    # A float column wrote 2020.0 as "2020.0" and matched nothing on an
    # integer or text side. Floats are now written as R writes them.
    cur = pd.DataFrame({"TIME_PERIOD": [2020.0, 2021.0, float("nan")], "OBS_VALUE": [1.0, 2.5, 3.0],
                        "x": [0.1 + 0.2, 1.0, 2.0]})
    ref = pd.DataFrame({"TIME_PERIOD": [2020, 2021, None], "OBS_VALUE": [1, 2, 3],
                        "x": [0.3, 1.0, 2.0]}).astype({"TIME_PERIOD": "Int64"})
    res = m.dw_compare(cur, ref, by=["TIME_PERIOD"], value_cols=["OBS_VALUE", "x"])
    s = res["summary"].iloc[0]
    assert (int(s["added"]), int(s["removed"]), int(s["changed"])) == (0, 0, 1)
    assert res["changed"]["TIME_PERIOD"].tolist() == ["2021"]
    # The same against a file, which dw_compare reads as text.
    path = tmp_path / "ref.csv"
    path.write_text("TIME_PERIOD,OBS_VALUE\n2020,1\n2021,2\n", encoding="utf-8")
    res = m.dw_compare(cur.iloc[:2], path, by=["TIME_PERIOD"], value_cols=["OBS_VALUE"])
    s = res["summary"].iloc[0]
    assert (int(s["added"]), int(s["removed"]), int(s["changed"])) == (0, 0, 1)


def _unreadable(ref) -> str:
    with warnings.catch_warnings():
        warnings.simplefilter("ignore")
        with pytest.raises(ValueError) as err:
            m.dw_compare(CUR, str(ref), by=["k"])
    msg = assert_envelope(err.value, "dw_compare")
    assert "the reference file exists but cannot be read" in msg
    assert "Only a missing reference is a first deposit." in msg
    return msg


CUR = pd.DataFrame({"k": ["a", "b"], "v": ["1", "2"]})


def test_only_a_missing_reference_is_a_first_deposit(tmp_path):
    # #320: until then any reference dw_use() could not read was a first
    # deposit, so a damaged deposit reported every current row as added.
    zero = tmp_path / "zero.csv"
    zero.write_bytes(b"")
    _unreadable(zero)
    folder = tmp_path / "folder.csv"
    folder.mkdir()
    _unreadable(folder)
    bad = tmp_path / "bad.csv"
    bad.write_bytes(b"k,v\na,\xff\xfe\nb,2\n")
    assert "utf-8" in _unreadable(bad).lower()
    # A header with no rows reads: an empty reference, a first deposit.
    header = tmp_path / "header.csv"
    header.write_bytes(b"k,v\n")
    with pytest.warns(UserWarning, match="treated as a first deposit"):
        res = m.dw_compare(CUR, str(header), by=["k"])
    assert _counts(res) == (2, 0)
