"""dw_use reads a blank cell, and a cell of whitespace only, as missing (#320).

A cell of spaces, a tab, a no-break space or any other Unicode space,
quoted or not, reads as NaN, as R reads it as NA and Stata as "". pandas
kept it as text, and a number column with such a cell became a column of
text. The parity case use_whitespace_cell checks that the three languages
agree. Mirror of r/tests/testthat/test-dw_io-csv-blank.R.
"""

from __future__ import annotations

import pandas as pd

import cso_toolkit as m
from cso_toolkit import dw_io


def _write(path, text: str) -> str:
    path.write_bytes(text.encode("utf-8"))
    return str(path)


def test_a_whitespace_cell_reads_as_missing_in_text_and_number_columns(tmp_path):
    p = _write(tmp_path / "ws.csv",
               'id,s,n\n1,x,1\n2,   ,2\n3,"   ",3\n4,\t,4\n5,\u00a0,5\n6,\u3000,6\n7,x,"  "\n8, a ,8\n')
    x = m.dw_use(p)
    assert x["s"].isna().tolist() == [False, True, True, True, True, True, False, False]
    assert x["s"].iloc[7] == " a "
    assert pd.api.types.is_numeric_dtype(x["n"])
    assert x["n"].isna().tolist() == [False] * 6 + [True, False]
    assert x["n"].iloc[0] == 1


def test_a_clean_number_column_keeps_its_type(tmp_path):
    p = _write(tmp_path / "clean.csv", "id,n\n1,1\n2,2\n")
    assert str(m.dw_use(p)["n"].dtype) == "int64"


def test_a_tsv_whitespace_cell_is_missing_too(tmp_path):
    p = _write(tmp_path / "ws.tsv", 'id\ts\tn\n1\t"  "\t3\n2\ty\t\u00a0\n')
    x = m.dw_use(p)
    assert x["s"].isna().tolist() == [True, False]
    assert pd.api.types.is_numeric_dtype(x["n"]) and x["n"].isna().tolist() == [False, True]


def test_the_callers_own_na_choice_is_kept(tmp_path):
    p = _write(tmp_path / "ws.csv", 'id,n\n1,7\n2,"  "\n')
    x = m.dw_use(p, keep_default_na=False)
    assert x["n"].tolist() == ["7", "  "]
    x = m.dw_use(p, dtype={"n": str})
    assert x["n"].tolist() == ["7", "  "]


def test_the_whitespace_set_is_the_unicode_white_space_property():
    ws = ["\t", "\n", "\x0b", "\x0c", "\r", " ", "\x85", "\xa0", "\u1680",
          *[chr(c) for c in range(0x2000, 0x200B)], "\u2028", "\u2029",
          "\u202f", "\u205f", "\u3000"]
    assert all(dw_io._is_blank_str(c) for c in ws)
    assert dw_io._is_blank_str("")
    # Not White_Space: zero-width space, the ASCII separators str.isspace()
    # takes, and the byte-order mark.
    assert not any(dw_io._is_blank_str(c) for c in ["\u200b", "\x1c", "\x1f", "\ufeff", "a", None])
    assert len(set(dw_io._WS_CHARS)) == 25
