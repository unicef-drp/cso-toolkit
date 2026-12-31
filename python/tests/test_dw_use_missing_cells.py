"""dw_use: only a blank, an empty quoted field, NA and whitespace are missing.

In a text file and in an Excel file (#605); .xlsm is read, not written (#358).
Mirror of r/tests/testthat/test-dw_use-missing-cells.R. The parity cases are
use_na_spellings and use_excel_missing.
"""

from __future__ import annotations

from pathlib import Path

import pandas as pd
import pytest

import cso_toolkit as m

FIX = Path(__file__).resolve().parents[2] / "conformance" / "fixtures"


def _csv(path: Path) -> Path:
    path.write_text("id,s,n\n1,None,1\n2,N/A,NULL\n3,nan,3\n4,NA,4\n", encoding="utf-8")
    return path


def test_none_null_and_the_like_are_text_in_a_csv(tmp_path):
    x = m.dw_use(_csv(tmp_path / "s.csv"))
    assert x["s"].tolist()[:3] == ["None", "N/A", "nan"]
    assert pd.isna(x["s"].iloc[3])
    assert x["n"].tolist() == ["1", "NULL", "3", "4"]


@pytest.mark.parametrize("own", [{"keep_default_na": True}, {"na_values": ["-"]}])
def test_a_caller_can_have_the_rules_of_pandas_back(tmp_path, own):
    x = m.dw_use(_csv(tmp_path / "s.csv"), **own)
    assert x["s"].isna().tolist() == [True] * 4
    assert pd.api.types.is_numeric_dtype(x["n"])


def test_na_filter_off_keeps_every_cell(tmp_path):
    assert m.dw_use(_csv(tmp_path / "s.csv"), na_filter=False)["s"].tolist() == ["None", "N/A", "nan", "NA"]


@pytest.mark.parametrize("ext", ["xlsx", "xlsm"])
def test_an_excel_file_follows_the_rule_of_text_files(ext):
    x = m.dw_use(FIX / f"excel_missing.{ext}")
    gone = [False, True, True, True, True, False]
    for c in ("s", "n", "d"):
        assert x[c].isna().tolist() == gone, c
    assert x["n"].dtype == "float64"
    assert pd.api.types.is_datetime64_any_dtype(x["d"])
    assert x["none"].tolist() == ["1", "2", "None", "4", "5", "6"]
    assert x["null"].tolist() == ["a", "b", "NULL", "nan", "N/A", "c"]


def test_every_sheet_follows_the_rule_and_a_callers_na_values_win():
    book = FIX / "excel_missing.xlsx"
    sheets = m.dw_use(book, sheet=None)
    assert list(sheets) == ["Data"]
    assert sheets["Data"]["n"].isna().sum() == 4
    x = m.dw_use(book, na_values=["x"], keep_default_na=False)
    assert pd.isna(x["s"].iloc[0]) and x["s"].iloc[2] == "NA"


def test_an_xlsm_is_not_written(tmp_path):
    with pytest.raises(ValueError, match=r"\(\.xlsm\) is not written") as err:
        m.dw_save(pd.DataFrame({"a": [1]}), tmp_path / "out.xlsm")
    assert "Fix: save as .xlsx" in str(err.value)
    assert list(tmp_path.iterdir()) == []


# ---- a column of numbers, and a column of codes (v0.22.0) ------------------
# The parity cases are use_number_spellings and use_excel_codes.

def test_a_spelling_of_no_number_is_missing_in_a_number_column_with_a_warning(tmp_path):
    p = tmp_path / "n.csv"
    p.write_text("id,n,s,near\n1,1.5,a,1\n2,NaN,NaN,nAn\n3, #N/A ,b,3\n4,  ,c,4\n", encoding="utf-8")
    with pytest.warns(UserWarning, match=r"USE_CELLS_AS_MISSING: 2 cell\(s\)(?s:.*)column\(s\) n: #N/A, NaN\.") as w:
        x = m.dw_use(p)
    assert len(w) == 1
    assert x["n"].dtype == "float64" and x["n"].isna().tolist() == [False, True, True, True]
    assert x["s"].tolist() == ["a", "NaN", "b", "c"]
    assert x["near"].tolist() == ["1", "nAn", "3", "4"]


@pytest.mark.filterwarnings("error")
def test_a_callers_dtype_keeps_the_spelling(tmp_path):
    p = tmp_path / "n.csv"
    p.write_text("n\n1\nNaN\n", encoding="utf-8")
    assert m.dw_use(p, dtype=str)["n"].tolist() == ["1", "NaN"]


def test_an_excel_column_with_a_text_cell_is_text():
    x = m.dw_use(FIX / "excel_codes.xlsx")
    assert x["code"].tolist() == ["01", "02", "010", "99"]
    assert x["mixed"].tolist() == ["1", "x", "0.5", "100000"]
    assert x["with_date"].tolist() == ["43832", "n/a", "3", "1.5"]
    assert x["with_flag"].tolist() == ["TRUE", "yes", "FALSE", "no"]
    assert x["error"].isna().tolist() == [False, True, False, False]
    # An argument about types gives pandas' own rules back.
    assert m.dw_use(FIX / "excel_codes.xlsx", dtype={"code": int})["code"].tolist() == [1, 2, 10, 99]
