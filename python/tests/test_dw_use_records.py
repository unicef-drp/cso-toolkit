"""What dw_use() leaves behind: a record of a file that has none, a line in
reads.yml and the section "Files read" of the report.

The parity case ``read_records`` compares the three languages; here is the
rest: which changes of a file are not told, records that cannot be read or
written, the folder of the records, what is not known, and the setting that
turns it off. Mirrors: r/tests/testthat/test-dw_use-records.R,
stata/tests/test_dw_use_records.do.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import time
import warnings
from pathlib import Path

import pandas as pd
import pytest
import yaml

import cso_toolkit as m
from cso_toolkit import _state, dw_io


@pytest.fixture
def reads(tmp_path, monkeypatch):
    for f in ("teams/raw/ed", "teams/wrk", "z", "project"):
        (tmp_path / f).mkdir(parents=True)
    for name in ("CSO_USER_ID", "CSO_RUN_DIR"):
        monkeypatch.delenv(name, raising=False)
    monkeypatch.setenv("USERNAME", "ana")
    t = str(tmp_path).replace("\\", "/")
    _state.configure(dw_mode="producer", teamsRawData=f"{t}/teams/raw", teamsRawDataCanonical=f"{t}/teams/raw",
                     teamsWrkData=f"{t}/teams/wrk", teamsWrkDataCanonical=f"{t}/teams/wrk",
                     teamsFolder=f"{t}/teams", teamsFolderCanonical=f"{t}/teams", dwZDrive=f"{t}/z", dw_z_available=False,
                     dw_records_dir=f"{t}/records", dw_verbose=False)
    return tmp_path


def put(f: Path, text: str) -> Path:
    f.write_bytes(text.encode("utf-8"))
    return f


def side(f: Path) -> Path:
    return Path(f"{f}.provenance.json")


def use(f: Path, **kw):
    """The data, and the codes of what was raised."""
    with warnings.catch_warnings(record=True) as got:
        warnings.simplefilter("always")
        x = m.dw_use(str(f), **kw)
    return x, [c for w in got for c in re.findall(r"\] ([A-Z]+_[A-Z_]+)", str(w.message))]


def under(top: Path) -> list:
    return sorted(p.relative_to(top).as_posix() for p in top.rglob("*") if p.is_file())


def test_the_other_line_endings_are_the_same_file_and_an_office_file_that_changed_is_not_told(reads):
    f = put(reads / "teams/raw/ed/a.csv", "id,v\nx,1\n")
    put(side(f), json.dumps({"sha256": hashlib.sha256(b"id,v\r\nx,1\r\n").hexdigest()}))
    assert use(f)[1] == []
    x = reads / "teams/raw/ed/a.xlsx"
    pd.DataFrame({"id": ["x"], "v": [1]}).to_excel(x, index=False)
    put(side(x), '{"sha256": "00"}')
    assert use(x)[1] == []
    assert yaml.safe_load((reads / "records/ed/reads.yml").read_text(encoding="utf-8"))["files"]["raw/ed/a.xlsx"]["record"] == "found"


def test_a_workbooks_record_gives_the_rows_and_columns_of_its_first_sheet_and_says_so(reads):
    x = reads / "teams/raw/ed/a.xlsx"
    with pd.ExcelWriter(x) as w:
        pd.DataFrame({"id": ["x", "y"], "v": [1, 2]}).to_excel(w, sheet_name="one", index=False)
        pd.DataFrame({"z": [1]}).to_excel(w, sheet_name="two", index=False)
    use(x)
    assert json.loads(side(x).read_text(encoding="utf-8"))["schema"] == {"rows": 2, "cols": 2, "columns": ["id", "v"], "sheet": 1}


def test_with_options_for_the_reader_the_rows_and_columns_are_not_known(reads):
    f = put(reads / "teams/raw/ed/a.csv", "id,v\nx,1\ny,2\n")
    use(f, nrows=1)
    r = json.loads(side(f).read_text(encoding="utf-8"))
    assert "schema" in r and r["schema"] is None
    assert r["sha256"] == hashlib.sha256(f.read_bytes()).hexdigest()


def test_a_record_that_cannot_be_read_is_left_as_it_is(reads):
    f = put(reads / "teams/raw/ed/a.csv", "id,v\nx,1\n")
    put(side(f), "not a record")
    assert use(f)[1] == []
    assert side(f).read_text(encoding="utf-8") == "not a record"


def test_a_record_or_a_list_that_cannot_be_written_is_a_warning_and_the_data_are_returned(reads):
    _state.dw_mode = "reviewer"
    f = put(reads / "teams/raw/ed/a.csv", "id,v\nx,1\n")
    put(reads / "records", "a file where the folder should be")
    x, codes = use(f)
    assert list(x["id"]) == ["x"]
    assert codes and set(codes) == {"USE_RECORD_NOT_WRITTEN"}
    assert under(reads / "teams") == ["raw/ed/a.csv"]


def test_a_records_folder_given_by_a_relative_path_is_below_the_projects_folder(reads):
    _state.configure(dw_mode="reviewer", dw_records_dir="records", rootFolder=str(reads / "project"))
    use(put(reads / "teams/raw/ed/a.csv", "id,v\nx,1\n"))
    assert under(reads / "project") == ["records/ed/read/a.csv.json", "records/ed/reads.yml", "records/ed/report_reviewer.md"]


def test_dw_record_reads_turns_it_off_record_goes_before_it_and_another_value_stops(reads):
    f = put(reads / "teams/raw/ed/a.csv", "id,v\nx,1\n")
    _state.configure(dw_record_reads=False)
    use(f)
    assert under(reads) == ["teams/raw/ed/a.csv"]
    use(f, record=True)
    assert side(f).exists()
    _state.dw_record_reads = "yes"
    with pytest.raises(ValueError, match="dw_record_reads"):
        m.dw_use(str(f))
    with pytest.raises(ValueError, match="`record`"):
        m.dw_use(str(f), record="no")


def test_a_session_with_no_mode_and_a_file_outside_the_deposit_leave_nothing(reads):
    use(put(reads / "project/a.csv", "id,v\nx,1\n"))
    f = put(reads / "teams/raw/ed/a.csv", "id,v\nx,1\n")
    _state.dw_mode = None
    use(f)
    assert under(reads) == ["project/a.csv", "teams/raw/ed/a.csv"]


def test_the_sha256_of_a_file_is_calculated_once_in_a_session_and_again_when_it_changes(reads, monkeypatch):
    f = put(reads / "teams/raw/ed/a.csv", "id,v\nx,1\n")
    os.utime(f, (time.time() - 60,) * 2)
    n, real = [], dw_io._sha256_file
    monkeypatch.setattr(dw_io, "_sha256_file", lambda p: (n.append(p), real(p))[1])
    one = dw_io._sha_once(str(f))
    assert dw_io._sha_once(str(f)) == one and len(n) == 1
    put(f, "id,v\nx,22\n")
    assert dw_io._sha_once(str(f)) != one and len(n) == 2
