"""``dw_save`` writes CSV, TSV and TXT with LF line endings on every system.

pandas' ``to_csv`` ends lines with ``os.linesep``: ``"\\r\\n"`` on Windows and
``"\\n"`` elsewhere, so the same data saved on two systems had different bytes,
and so a different sha256 in its provenance sidecar. ``dw_save`` now passes
``lineterminator="\\n"`` unless the caller passes one. Python mirror of
``r/tests/testthat/test-dw_save-line-endings.R``; parity case
``conformance/cases/save_line_endings.json``. On Windows these tests fail
without the fix; CI runs them on Windows, macOS and Linux.

L7-L9: a gzipped file's header holds no time and no file name, so two saves
of the same table give the same .gz bytes, as R's do.
"""

from __future__ import annotations

import gzip
import hashlib
import json
from pathlib import Path

import pandas as pd
import pytest

import cso_toolkit as m
from cso_toolkit import _state


@pytest.fixture(autouse=True)
def reviewer(monkeypatch):
    monkeypatch.setattr(_state, "dw_mode", "reviewer", raising=False)


def data() -> pd.DataFrame:
    return pd.DataFrame({"iso3": ["AFG", "BGD"], "value": [1.5, None], "note": ['a, "b"', ""]})


def raw_of(p: Path) -> bytes:
    return gzip.decompress(p.read_bytes()) if p.suffix == ".gz" else p.read_bytes()


@pytest.mark.parametrize("ext", ["csv", "tsv", "txt"])
def test_l1_text_formats_are_written_with_lf_only(tmp_path, ext):
    p = tmp_path / f"out.{ext}"
    m.dw_save(data(), path=p, provenance=False)
    b = raw_of(p)
    assert b.count(b"\r") == 0
    assert b.count(b"\n") == 3            # header and two rows
    assert b.endswith(b"\n")


def test_l2_a_gzipped_csv_holds_lf_only(tmp_path):
    p = tmp_path / "out.csv.gz"
    m.dw_save(data(), path=p, provenance=False)
    b = raw_of(p)
    assert b.count(b"\r") == 0
    assert b.count(b"\n") == 3


def test_l3_the_bytes_do_not_depend_on_the_system(tmp_path):
    p = tmp_path / "out.csv"
    m.dw_save(pd.DataFrame({"a": [1, 2], "b": ["x", "y"]}), path=p, provenance=False)
    assert p.read_bytes() == b"a,b\n1,x\n2,y\n"


def test_l4_a_callers_lineterminator_is_honoured(tmp_path):
    p = tmp_path / "crlf.csv"
    m.dw_save(pd.DataFrame({"a": [1, 2]}), path=p, provenance=False, lineterminator="\r\n")
    assert p.read_bytes() == b"a\r\n1\r\n2\r\n"


def test_l5_the_sidecar_sha256_is_the_hash_of_the_lf_bytes(tmp_path):
    p = tmp_path / "out.csv"
    m.dw_save(pd.DataFrame({"a": [1, 2], "b": ["x", "y"]}), path=p)
    sc = json.loads(Path(str(p) + ".provenance.json").read_text(encoding="utf-8"))
    assert sc["sha256"] == hashlib.sha256(b"a,b\n1,x\n2,y\n").hexdigest()


def gzip_header(p: Path) -> tuple[int, int]:
    """(FLG, MTIME) of a gzip file's header (RFC 1952, section 2.3)."""
    b = p.read_bytes()
    assert b[:3] == b"\x1f\x8b\x08"
    return b[3], int.from_bytes(b[4:8], "little")


def test_l7_the_gzip_header_holds_no_time_and_no_name(tmp_path):
    # pandas' gzip header recorded the save time and the temporary file's
    # name ("out.csv.gz.tmp"), so the .gz file's own hash changed on every
    # save. R's fwrite header holds neither.
    p = tmp_path / "out.csv.gz"
    m.dw_save(data(), path=p, provenance=False)
    flg, mtime = gzip_header(p)
    assert mtime == 0
    assert flg & 0x08 == 0                 # FNAME: no file name stored


def test_l8_two_saves_of_the_same_table_give_the_same_gz_bytes(tmp_path):
    a, b = tmp_path / "a.csv.gz", tmp_path / "b.csv.gz"
    m.dw_save(data(), path=a)
    m.dw_save(data(), path=b)
    assert a.read_bytes() == b.read_bytes()
    sa = json.loads(Path(str(a) + ".provenance.json").read_text(encoding="utf-8"))
    sb = json.loads(Path(str(b) + ".provenance.json").read_text(encoding="utf-8"))
    assert sa["sha256"] == sb["sha256"]


def test_l9_the_gzipped_text_is_the_uncompressed_file(tmp_path):
    x = pd.DataFrame({"a": [1, 2], "b": ["x", "é"]})
    m.dw_save(x, path=tmp_path / "t.csv", provenance=False)
    m.dw_save(x, path=tmp_path / "t.csv.gz", provenance=False)
    assert raw_of(tmp_path / "t.csv.gz") == (tmp_path / "t.csv").read_bytes()
    assert raw_of(tmp_path / "t.csv.gz") == "a,b\n1,x\n2,é\n".encode("utf-8")


def test_l10_a_callers_encoding_and_errors_reach_the_gzip_writer(tmp_path):
    # The text wrapper owns the encoder, so encoding= and errors= must reach
    # it: pandas' own gzip writer honoured both.
    x = pd.DataFrame({"a": ["é"]})
    m.dw_save(x, path=tmp_path / "r.csv.gz", provenance=False, encoding="ascii", errors="replace")
    assert raw_of(tmp_path / "r.csv.gz") == b"a\n?\n"
    m.dw_save(x, path=tmp_path / "l.csv.gz", provenance=False, encoding="latin-1")
    assert raw_of(tmp_path / "l.csv.gz") == b"a\n\xe9\n"
    with pytest.raises(UnicodeEncodeError):
        m.dw_save(x, path=tmp_path / "s.csv.gz", provenance=False, encoding="ascii")


def test_l6_values_survive_the_round_trip(tmp_path, monkeypatch):
    monkeypatch.setattr(_state, "dw_mode", None, raising=False)  # dw_use reads the path as given
    p = tmp_path / "rt.csv"
    x = data()
    m.dw_save(x, path=p, provenance=False)
    y = m.dw_use(p)
    assert list(y["iso3"]) == list(x["iso3"])
    assert y["value"].iloc[0] == 1.5 and pd.isna(y["value"].iloc[1])
    assert list(y["note"].fillna("")) == list(x["note"])
