"""dw_compare stops when a ``by`` column is missing from a side, or when the
``by`` keys do not identify the rows of a side, as Stata's dw_compare does
(#455). Before, Python left a missing column out of the key without a
message and merged repeated keys many to many. The keys are checked after
the folding dw_compare applies, since that is what it merges on. Mirror of
r/tests/testthat/test-dw_compare-keys.R; the parity case compare_bad_keys
checks that the three languages agree.
"""

from __future__ import annotations

import re
import warnings

import pandas as pd
import pytest

import cso_toolkit as m

CUR = pd.DataFrame({"REF_AREA": ["AAA", "BBB", "CCC"], "TIME_PERIOD": [2020] * 3,
                    "OBS_VALUE": [1.0, 2.5, 3.0]})
REF = pd.DataFrame({"REF_AREA": ["AAA", "BBB", "DDD"], "TIME_PERIOD": [2020] * 3,
                    "OBS_VALUE": [1.0, 2.0, 4.0]})
DUP = pd.DataFrame({"REF_AREA": ["AAA", "AAA", "BBB"], "TIME_PERIOD": [2020] * 3,
                    "OBS_VALUE": [1.0, 2.0, 3.0]})
KEYS = ["REF_AREA", "TIME_PERIOD"]


def _refusal(**kw) -> str:
    with pytest.raises(ValueError) as e:
        m.dw_compare(**kw)
    return str(e.value)


def _counts(res) -> tuple:
    s = res["summary"].iloc[0]
    return int(s["added"]), int(s["removed"]), int(s["changed"])


def test_a_by_column_missing_from_both_sides_stops_naming_it_and_the_columns():
    msg = _refusal(current=CUR, reference=REF, by=["REF_AREA", "NO_SUCH_KEY"])
    assert msg.startswith("[cso_toolkit.dw_compare] the `by` columns are not all in both files")
    assert "missing from current: NO_SUCH_KEY" in msg
    assert "missing from the reference: NO_SUCH_KEY" in msg
    assert "columns of current: REF_AREA, TIME_PERIOD, OBS_VALUE" in msg
    assert re.search(r"\n  Why: .*\n  Fix: ", msg)


def test_a_by_column_missing_from_one_side_names_only_that_side():
    msg = _refusal(current=CUR.assign(X=1), reference=REF, by=["REF_AREA", "X"])
    assert "missing from the reference: X" in msg
    assert "missing from current" not in msg


def test_repeated_keys_stop_naming_the_side_the_count_and_one_key():
    msg = _refusal(current=DUP, reference=REF, by=KEYS)
    assert "the `by` keys are not unique" in msg
    assert ('in current, 1 row repeats a key; for example REF_AREA = "AAA", '
            'TIME_PERIOD = "2020" is on 2 rows') in msg
    assert "in the reference, 1 row repeats a key" in _refusal(current=CUR, reference=DUP, by=KEYS)
    msg = _refusal(current=pd.concat([DUP, DUP]), reference=DUP, by=KEYS)
    assert "in current, 4 rows repeat a key" in msg
    assert "in the reference, 1 row repeats a key" in msg


def test_keys_that_repeat_only_after_folding_stop_too():
    # "NA" and a blank both fold to "", and so does " AAA " to "AAA".
    msg = _refusal(current=pd.DataFrame({"k": ["NA", ""], "v": [1, 2]}),
                   reference=pd.DataFrame({"k": ["a"], "v": [1]}), by=["k"])
    assert 'for example k = "" is on 2 rows' in msg
    msg = _refusal(current=pd.DataFrame({"k": [" AAA ", "AAA"], "v": [1, 2]}),
                   reference=pd.DataFrame({"k": ["a"], "v": [1]}), by=["k"])
    assert 'for example k = "AAA" is on 2 rows' in msg


def test_unique_keys_one_empty_key_and_a_first_deposit_still_compare():
    assert _counts(m.dw_compare(CUR, REF, by=KEYS, value_cols=["OBS_VALUE"])) == (1, 1, 1)
    res = m.dw_compare(pd.DataFrame({"k": [None, "a"], "v": [1, 2]}),
                       pd.DataFrame({"k": ["a", ""], "v": [2, 1]}), by=["k"])
    assert _counts(res) == (0, 0, 0)
    with warnings.catch_warnings():
        warnings.simplefilter("ignore")
        assert _counts(m.dw_compare(CUR, None, by=KEYS))[0] == 3


def test_by_as_one_string_is_one_column_as_in_r():
    assert _counts(m.dw_compare(CUR, REF, by="REF_AREA", value_cols=["OBS_VALUE"])) == (1, 1, 1)


def test_no_by_columns_stops_with_the_envelope():
    msg = _refusal(current=CUR, reference=REF, by=[])
    assert msg.startswith("[cso_toolkit.dw_compare] no `by` columns were given.")


def _verdict(a, b) -> str:
    r = m.dw_compare(pd.DataFrame({"k": ["a"], "v": [a]}), pd.DataFrame({"k": ["a"], "v": [b]}),
                     by=["k"], value_cols=["v"])
    return "changed" if len(r["changed"]) else "same"


@pytest.mark.parametrize("a,b,want", [
    ("x", "x\u00a0", "same"),
    ("\u3000x\t", "x", "same"),
    ("\u00a0NA", "", "same"),
    (".", "", "same"),
    ("N/A", "NULL", "same"),
    ("nan", "", "changed"),
    ("None", "", "changed"),
    ("na", "", "changed"),
    ("x\x1c", "x", "changed"),
])
def test_the_fold_trims_unicode_spaces_and_folds_only_the_five_spellings(a, b, want):
    # #320: one rule in all three languages. Python also folded "nan" and
    # "None", which can be a real category; a real NaN or None is still
    # missing. U+001C, which str.isspace() takes, is not trimmed.
    assert _verdict(a, b) == want


def test_a_real_nan_or_none_is_still_missing():
    assert _verdict(float("nan"), "") == "same"
    assert _verdict(None, "NA") == "same"
