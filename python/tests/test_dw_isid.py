"""dw_isid: Stata-style uniqueness check on a key tuple.

Python port of r/tests/testthat/test-dw_io-isid.R, plus missing (NA) keys
counted as duplicates, which the parity case isid_keys checks in both
languages (QA audit, io-core gap 18).
"""

from __future__ import annotations

import pandas as pd
import pytest

from cso_toolkit import dw_isid


def _envelope(exc):
    msg = str(exc)
    assert msg.startswith("[cso_toolkit.dw_isid] "), msg[:160]
    assert "Fix:" in msg, msg[:300]
    return msg


def test_unique_keys_pass():
    df = pd.DataFrame({"REF_AREA": ["AGO", "BFA", "CIV"], "value": [1, 2, 3]})
    assert dw_isid(df, keys=["REF_AREA"]) is True


def test_an_empty_frame_passes():
    df = pd.DataFrame({"REF_AREA": pd.Series([], dtype=str), "value": pd.Series([], dtype=float)})
    assert dw_isid(df, keys=["REF_AREA"]) is True


def test_composite_keys_pass():
    df = pd.DataFrame({"REF_AREA": ["AGO", "AGO", "BFA"], "SEX": ["F", "M", "F"],
                       "value": [1, 2, 3]})
    assert dw_isid(df, keys=["REF_AREA", "SEX"]) is True


def test_duplicate_rows_raise_with_the_envelope():
    df = pd.DataFrame({"REF_AREA": ["AGO", "AGO", "BFA"], "value": [1, 1, 2]})
    with pytest.raises(ValueError) as err:
        dw_isid(df, keys=["REF_AREA"], where="test")
    msg = _envelope(err.value)
    assert "(test) 2 duplicate row(s) on key (REF_AREA)" in msg


def test_keys_missing_from_the_data_raise():
    df = pd.DataFrame({"a": [1, 2, 3], "b": [4, 5, 6]})
    with pytest.raises(ValueError) as err:
        dw_isid(df, keys=["missing_col"], where="test")
    msg = _envelope(err.value)
    assert "keys not in data: missing_col" in msg


def test_two_missing_keys_are_duplicates():
    df = pd.DataFrame({"REF_AREA": ["AGO", None, None], "value": [1, 2, 3]})
    with pytest.raises(ValueError) as err:
        dw_isid(df, keys=["REF_AREA"], where="test")
    assert "2 duplicate row(s)" in _envelope(err.value)
