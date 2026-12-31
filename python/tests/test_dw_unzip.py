"""dw_unzip(): the files of a zip, beside it, each with a record.

The parity case ``unzip`` compares the three languages; here is the rest: the
names that are refused, the zip formats, a file placed by hand, a zip whose
record is of another content, a copy that fails, what stops the call, and what
it leaves in reads.yml (parity case ``unzip_reads`` has the main path).
Mirrors: r/tests/testthat/test-dw_unzip.R, stata/tests/test_dw_unzip.do.
"""

from __future__ import annotations

import json
import shutil
from pathlib import Path

import pytest
import yaml

import cso_toolkit as m
from cso_test_helpers import fixture_path
from cso_toolkit import _state


@pytest.fixture
def zips(tmp_path, monkeypatch):
    """A producer's session in temporary folders, with these zips in raw/src."""
    raw = tmp_path / "teams/raw"
    (raw / "src").mkdir(parents=True)
    (tmp_path / "z").mkdir()
    for name in ("CSO_USER_ID", "CSO_RUN_DIR"):
        monkeypatch.delenv(name, raising=False)
    monkeypatch.setenv("USERNAME", "ana")
    _state.configure(dw_mode="producer", teamsRawData=str(raw), teamsRawDataCanonical=str(raw),
                     teamsFolder=str(tmp_path / "teams"), teamsFolderCanonical=str(tmp_path / "teams"),
                     dwZDrive=str(tmp_path / "z"), dw_z_available=True, dw_verbose=False)

    def put(*names: str) -> Path:
        for n in names:
            shutil.copyfile(fixture_path(f"download/{n}"), raw / "src" / n)
        return tmp_path
    return put


def tree(top: Path) -> list:
    return sorted(str(p.relative_to(top)) for p in top.rglob("*"))


def record(f: Path) -> dict:
    return json.loads(Path(f"{f}.provenance.json").read_text(encoding="utf-8"))


def test_a_name_that_would_save_a_file_elsewhere_twice_or_as_a_record_is_refused(zips):
    top = zips("names_outside.zip", "names_twice.zip", "names_kept.zip")
    was = tree(top)
    for name, message in (("names_outside", "outside the zip's folder"), ("names_twice", "two files have the same name"),
                          ("names_kept", "for its own files")):
        with pytest.raises(ValueError, match=message):
            m.dw_unzip(f"src/{name}.zip")
    assert tree(top) == was
    # The other file can still be named.
    for name in ("names_outside", "names_kept"):
        assert list(m.dw_unzip(f"src/{name}.zip", files=["good.csv"])["file"]) == [f"src/{name}/good.csv"]
    assert not (top / "teams/raw/outside.csv").exists()


def test_a_zip_with_a_password_stops_and_a_zip64_file_is_extracted(zips):
    top = zips("password.zip", "zip64.zip")
    with pytest.raises(Exception, match="COPY_DAMAGED"):
        m.dw_unzip("src/password.zip")
    assert not (top / "teams/raw/src/password").exists()
    got = m.dw_unzip("src/zip64.zip").iloc[0]
    assert (got["status"], got["bytes"], bool(got["same_as_deposit"])) == ("new", 9, True)
    assert Path(got["path"]).read_bytes() == b"id,v\nx,1\n"


def test_a_file_placed_by_hand_is_kept_and_its_record_does_not_say_who_saved_it(zips):
    top = zips("zip64.zip")
    here = top / "teams/raw/src/zip64"
    here.mkdir()
    (here / "good.csv").write_bytes(b"id,v\nx,1\n")
    assert list(m.dw_unzip("src/zip64.zip")["status"]) == ["same"]
    r = record(here / "good.csv")
    assert (r["user"], r["written_at"], r["metadata"]["url"]) == (None, None, None)
    assert r["metadata"]["zip"] == "raw/src/zip64.zip"
    assert (top / "z/raw/src/zip64/good.csv").exists()


def test_a_zip_whose_record_is_of_another_content_warns_and_that_record_is_not_used(zips):
    top = zips("zip64.zip")
    (top / "teams/raw/src/zip64.zip.provenance.json").write_text(json.dumps(
        {"sha256": "00", "vintage": "2024", "metadata": {"url": "https://example.org/a.zip", "fetched_at": "2026-01-01T00:00:00Z"}}),
        encoding="utf-8")
    with pytest.warns(UserWarning, match="USE_FILE_CHANGED"):
        m.dw_unzip("src/zip64.zip")
    r = record(top / "teams/raw/src/zip64/good.csv")
    assert (r["metadata"]["url"], r["vintage"]) == (None, None)


def test_a_copy_to_z_that_fails_is_a_warning_and_the_next_call_completes_it(zips):
    top = zips("zip64.zip")
    there = top / "z/raw/src/zip64"
    there.parent.mkdir(parents=True)
    there.write_text("a file where the folder should be", encoding="utf-8")
    with pytest.warns(UserWarning, match="DOWNLOAD_COPY_FAILED"):
        got = m.dw_unzip("src/zip64.zip")
    assert list(got["status"]) == ["new"]
    there.unlink()
    assert list(m.dw_unzip("src/zip64.zip")["status"]) == ["same"]
    assert tree(there) == ["good.csv", "good.csv.provenance.json", "unzip_manifest.json"]


def test_the_zip_may_be_given_by_a_full_path_in_the_raw_data_folder_and_nowhere_else(zips):
    top = zips("zip64.zip")
    assert list(m.dw_unzip(str(top / "teams/raw/src/zip64.zip"))["file"]) == ["src/zip64/good.csv"]
    shutil.copyfile(fixture_path("download/zip64.zip"), top / "a.zip")
    for p in (str(top / "a.zip"), "src/../../a.zip"):
        with pytest.raises(ValueError, match="must be inside the raw data folder"):
            m.dw_unzip(p)


def test_arguments_that_cannot_be_used_and_a_session_not_configured_stop_the_call(zips):
    top = zips("zip64.zip")
    for args, message in ((("",), "`path` must be one path"), (("src/zip64.zip", [1]), "`files` must be names"),
                          (("src/zip64.zip", None, None), "`overwrite` must be True or False")):
        with pytest.raises(ValueError, match=message):
            m.dw_unzip(*args)
    _state.teamsRawData = None
    with pytest.raises(Exception, match="session is not configured"):
        m.dw_unzip("src/zip64.zip")
    assert not (top / "teams/raw/src/zip64").exists()


def reads(top: Path) -> dict:
    """The files listed below the folder for records."""
    return {k: v for f in (top / "records").rglob("reads.yml") for k, v in yaml.safe_load(f.read_text(encoding="utf-8"))["files"].items()}


def test_a_zip_at_the_top_of_the_raw_data_folder_is_listed_and_a_file_of_it_is_not(zips):
    top = zips("zip64.zip")
    _state.configure(dw_records_dir=str(top / "records"))
    (top / "teams/raw/src/zip64.zip").rename(top / "teams/raw/zip64.zip")
    m.dw_use(m.dw_unzip("zip64.zip")["path"].iloc[0])
    assert list(reads(top)) == ["raw/zip64.zip"]
    # Nor does it leave an empty folder.
    assert [p.name for p in (top / "records").iterdir()] == ["_root"]


def test_a_file_whose_zip_is_listed_with_another_content_keeps_its_line(zips):
    top = zips("zip64.zip")
    _state.configure(dw_records_dir=str(top / "records"))
    got = m.dw_unzip("src/zip64.zip")
    f = top / "records/src/reads.yml"
    f.write_text(f.read_text(encoding="utf-8").replace(reads(top)["raw/src/zip64.zip"]["sha256"], "0" * 64), encoding="utf-8")
    m.dw_use(got["path"].iloc[0])
    assert sorted(reads(top)) == ["raw/src/zip64.zip", "raw/src/zip64/good.csv"]


def test_a_list_that_cannot_be_written_is_a_warning_and_the_files_are_extracted(zips):
    top = zips("zip64.zip")
    _state.configure(dw_records_dir=str(top / "records"))
    (top / "records").write_text("a file where the folder should be", encoding="utf-8")
    with pytest.warns(UserWarning) as told:
        got = m.dw_unzip("src/zip64.zip")
    assert list(got["status"]) == ["new"]
    assert all("USE_RECORD_NOT_WRITTEN" in str(w.message) for w in told)


def test_a_setting_that_cannot_be_used_stops_the_call_before_anything_is_saved(zips):
    top = zips("zip64.zip")
    _state.configure(dw_records_dir=str(top / "records"), dw_record_reads="yes")
    with pytest.raises(ValueError, match=r"\[cso_toolkit.dw_unzip\] `dw_record_reads` must be"):
        m.dw_unzip("src/zip64.zip")
    _state.configure(dw_record_reads=None, dw_fill_z="some")
    with pytest.raises(ValueError, match=r"\[cso_toolkit.dw_unzip\] Unknown dw_fill_z"):
        m.dw_unzip("src/zip64.zip")
    assert not (top / "teams/raw/src/zip64").exists() and not (top / "records").exists()
