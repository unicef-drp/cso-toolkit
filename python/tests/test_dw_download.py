"""dw_download_raw() and dw_download_files(). Mirror of
r/tests/testthat/test-dw_download.R. These tests keep these things true:

- a broken download never reaches the folder;
- a file that is there is never replaced by a different one unless asked;
- every completed download is recorded in the file's provenance;
- a reviewer's download goes to the sandbox, never to the deposit;
- a producer's download is also copied to Z:;
- only an address the session allows is downloaded;
- the manifest lists every file of the list, also one that failed.

Offline: the one function that reaches the network, ``_fetch``, is replaced
by one that writes a small file.
"""
from __future__ import annotations

import gzip
import hashlib
import json
import re
import zipfile
from pathlib import Path
from types import SimpleNamespace

import pandas as pd
import pytest

import cso_toolkit as m
from cso_toolkit import _state
from cso_toolkit import dw_download as dl
from cso_test_helpers import assert_envelope

URL = "https://example.org/a.csv.gz"
REAL_FETCH = dl._fetch
REL = "src/X/a.csv.gz"


def gz_bytes(text: str) -> bytes:
    return gzip.compress((text + "\n").encode("utf-8"), mtime=0)


def sha(p) -> str:
    return hashlib.sha256(Path(p).read_bytes()).hexdigest()


def sha_of(text: str) -> str:
    return hashlib.sha256(gz_bytes(text)).hexdigest()


def fake(text: str, last_modified="Fri, 13 Dec 2024 19:11:17 GMT"):
    """A stand-in for the network: a small gzip file with this text."""
    def fetch(url, path):
        Path(path).write_bytes(gz_bytes(text))
        return {"bytes": Path(path).stat().st_size, "md5": None, "last_modified": last_modified}
    return fetch


def reached(url, path):
    raise AssertionError("the network was reached")


def files_under(folder) -> list:
    return [p for p in Path(folder).rglob("*") if p.is_file()]


@pytest.fixture
def session(tmp_path, monkeypatch):
    """A session in temporary folders. In producer mode the raw data folder
    is the deposit; in reviewer mode it is a sandbox."""
    def make(mode: str, records: bool = False, fetch=None):
        canonical = tmp_path / "deposit" / "raw"
        raw = canonical if mode == "producer" else tmp_path / "sandbox" / "raw"
        z = tmp_path / "z" / "raw"
        for d in (canonical, raw, z):
            d.mkdir(parents=True, exist_ok=True)
        _state.configure(dw_mode=mode, teamsRawData=str(raw), teamsRawDataCanonical=str(canonical),
                         teamsFolder=str(raw.parent), teamsFolderCanonical=str(tmp_path / "deposit"),
                         dw_url_allowlist=[r"^https://example\.org/"], dw_z_available=True,
                         dwZDrive=str(tmp_path / "z"), dw_verbose=False, dw_debug=False,
                         rootFolder=None, dw_records_dir=None)
        monkeypatch.setenv("USERNAME", "bob")
        if records:
            (tmp_path / "project").mkdir()
            _state.configure(rootFolder=str(tmp_path / "project"), dw_records_dir="records")
        s = SimpleNamespace(top=tmp_path, raw=raw, canonical=canonical, z=z,
                            records=tmp_path / "project" / "records")
        s.fetch = lambda f: monkeypatch.setattr(dl, "_fetch", f)
        s.fetch(fetch or reached)
        return s
    return make


def side_of(folder) -> Path:
    return Path(folder) / (REL + ".provenance.json")


def downloads(folder) -> list:
    return json.loads(side_of(folder).read_text(encoding="utf-8"))["metadata"]["downloads"]


def one(frame: pd.DataFrame) -> dict:
    assert len(frame) == 1
    return frame.iloc[0].to_dict()


# ---- one file ---------------------------------------------------------------

def test_a_new_file_is_saved_with_its_provenance(session):
    s = session("producer", fetch=fake("a,1"))
    r = m.dw_download_raw(URL, REL, vintage="2024")
    assert list(r.columns) == ["file", "status", "bytes", "sha256", "last_modified", "same_as_deposit",
                               "z", "z_filled_by"]
    row = one(r)
    assert row["status"] == "new"
    assert row["sha256"] == sha(s.raw / REL)
    assert row["last_modified"] == "Fri, 13 Dec 2024 19:11:17 GMT"
    p = json.loads(side_of(s.raw).read_text(encoding="utf-8"))
    assert p["sha256"] == row["sha256"]
    assert {k: p[k] for k in ("format", "user", "dw_mode", "vintage")} == {
        "format": "gz", "user": "bob", "dw_mode": "producer", "vintage": "2024"}
    assert p["metadata"]["url"] == URL
    assert [x["status"] for x in p["metadata"]["downloads"]] == ["new"]
    # dw_provenance_read() reads the record
    assert m.dw_provenance_read(s.raw / REL, verbose=False)["sha256"] == row["sha256"]


def test_a_file_placed_by_hand_is_kept_and_gets_its_provenance(session):
    s = session("producer", fetch=fake("a,1"))
    (s.raw / REL).parent.mkdir(parents=True)
    (s.raw / REL).write_bytes(gz_bytes("a,1"))
    assert one(m.dw_download_raw(URL, REL))["status"] == "same"
    p = json.loads(side_of(s.raw).read_text(encoding="utf-8"))
    assert p["written_at"] is None      # nobody knows who placed it
    assert p["metadata"]["downloads"][0]["status"] == "same"


def test_every_download_is_recorded_also_when_the_file_is_the_same(session):
    s = session("producer", fetch=fake("a,1"))
    m.dw_download_raw(URL, REL)
    first = json.loads(side_of(s.raw).read_text(encoding="utf-8"))
    m.dw_download_raw(URL, REL)
    p = json.loads(side_of(s.raw).read_text(encoding="utf-8"))
    assert [x["status"] for x in p["metadata"]["downloads"]] == ["new", "same"]
    assert p["written_at"] == first["written_at"]   # who saved the file does not change


def test_a_different_file_stops_and_is_replaced_only_when_asked(session):
    s = session("producer", fetch=fake("a,1"))
    m.dw_download_raw(URL, REL)
    was = sha(s.raw / REL)
    s.fetch(fake("a,2"))
    with pytest.raises(FileExistsError, match="is different from the file already in") as e:
        m.dw_download_raw(URL, REL)
    assert_envelope(e.value, "dw_download_raw")
    assert sha(s.raw / REL) == was
    assert one(m.dw_download_raw(URL, REL, overwrite=True))["status"] == "replaced"
    assert sha(s.raw / REL) == sha_of("a,2")
    assert downloads(s.raw)[-1]["replaced_sha256"] == was
    assert sha(s.z / REL) == sha_of("a,2")


def test_a_reviewer_is_told_to_delete_the_sandbox_copy_not_to_overwrite(session):
    s = session("reviewer", fetch=fake("a,1"))
    m.dw_download_raw(URL, REL)
    s.fetch(fake("a,2"))
    with pytest.raises(FileExistsError, match="is different from the file already in") as e:
        m.dw_download_raw(URL, REL)
    assert "delete the sandbox copy, then call again" in str(e.value) and "overwrite=True" not in str(e.value)
    with pytest.raises(PermissionError, match="A reviewer session does not replace a downloaded file"):
        m.dw_download_raw(URL, REL, overwrite=True)


def test_the_checksum_of_a_replaced_file_is_kept_also_for_a_file_placed_by_hand(session):
    s = session("producer", fetch=fake("a,1"))
    (s.raw / REL).parent.mkdir(parents=True)
    (s.raw / REL).write_bytes(gz_bytes("by hand"))
    was = sha(s.raw / REL)
    m.dw_download_raw(URL, REL, overwrite=True)
    assert downloads(s.raw)[0]["replaced_sha256"] == was
    m.dw_download_raw(URL, REL)
    assert downloads(s.raw)[1]["replaced_sha256"] is None


def kept_in(folder) -> list:
    return sorted(p.name for p in ((Path(folder) / REL).parent / "_superseded").iterdir() if p.suffix != ".json")


def test_a_replaced_file_is_kept_and_the_note_names_it(session, capsys):
    s = session("producer", fetch=fake("a,1"))
    m.dw_download_raw(URL, REL)
    was = (s.raw / REL).read_bytes()
    s.fetch(fake("a,2"))
    m.dw_warnings(clear=True)
    m.dw_download_raw(URL, REL, overwrite=True)
    (name,) = kept_in(s.raw)
    assert re.fullmatch(r"a__\d{8}T\d{6}Z__" + hashlib.sha256(was).hexdigest()[:8] + r"\.csv\.gz", name)
    assert ((s.raw / REL).parent / "_superseded" / name).read_bytes() == was
    assert kept_in(s.z) == [name]
    assert downloads(s.raw)[-1]["kept_as"] == f"_superseded/{name}"
    note = m.dw_warnings(clear=True).iloc[0]
    assert (note["code"], note["level"], note["function"]) == ("DOWNLOAD_REPLACED", "note", "dw_download_raw")
    assert "in the raw data folder and Z:" in note["message"]
    assert f"_superseded/{name} ({len(was)} bytes)." in note["fix"]
    assert "DOWNLOAD_REPLACED" in capsys.readouterr().err


def test_two_places_with_different_files_keep_each_its_own(session):
    s = session("producer", fetch=fake("a,3"))
    for folder, text in ((s.raw, "a,1"), (s.z, "a,2")):
        (folder / REL).parent.mkdir(parents=True)
        (folder / REL).write_bytes(gz_bytes(text))
    m.dw_warnings(clear=True)
    m.dw_download_raw(URL, REL, overwrite=True)
    (one_name,), (other,) = kept_in(s.raw), kept_in(s.z)
    assert one_name != other
    fix = m.dw_warnings(clear=True)["fix"].iloc[0]
    assert f"{one_name} (" in fix and "in the raw data folder" in fix and f"{other} (" in fix and "in Z:" in fix


def test_a_file_that_cannot_be_kept_is_not_replaced(session):
    s = session("producer", fetch=fake("a,1"))
    m.dw_download_raw(URL, REL)
    was = sha(s.raw / REL)
    s.fetch(fake("a,2"))
    # A file in the place of the folder: nothing can be kept there.
    ((s.raw / REL).parent / "_superseded").write_text("x")
    with pytest.raises(OSError, match="could not be kept") as e:
        m.dw_download_raw(URL, REL, overwrite=True)
    assert_envelope(e.value, "dw_download_raw")
    assert "Nothing was replaced" in str(e.value)
    assert sha(s.raw / REL) == sha(s.z / REL) == was and len(downloads(s.raw)) == 1
    ((s.raw / REL).parent / "_superseded").unlink()
    ((s.z / REL).parent / "_superseded").write_text("x")
    m.dw_warnings(clear=True)
    with pytest.warns(UserWarning, match="copy to Z: failed: the file there could not be kept"):
        m.dw_download_raw(URL, REL, overwrite=True)
    assert sha(s.raw / REL) == sha_of("a,2") and sha(s.z / REL) == was
    assert "replaced in the raw data folder by" in m.dw_warnings(clear=True)["message"].iloc[-1]


@pytest.mark.parametrize("name, end", [("a.csv.gz", "csv.gz"), ("a.b.zip", "zip"), ("a.population.gz", "gz"),
                                       ("a.gz", "gz"), ("A.CSV.GZ", "CSV.GZ"), ("csv.gz", "gz")])
def test_the_whole_end_of_a_name_stays_at_the_end(name, end):
    assert dl._ext(name) == end


def test_a_broken_download_leaves_nothing_behind(session):
    s = session("producer")

    def refuse(url, path):
        raise OSError("the server answered 404")

    def page(url, path):
        Path(path).write_text("<html>not found</html>")
        return {"bytes": None}

    def short(url, path):
        Path(path).write_bytes(gz_bytes("a,1"))
        return {"bytes": Path(path).stat().st_size + 10}

    def damaged(url, path):
        Path(path).write_bytes(gz_bytes("a,1"))
        return {"bytes": Path(path).stat().st_size, "md5": "0" * 32}

    def empty(url, path):
        Path(path).write_bytes(b"")
        return {"bytes": 0}

    for fetch, message in ((refuse, "could not be downloaded"), (page, "not a gzip file"), (short, "incomplete"),
                           (damaged, "damaged"), (empty, "nothing was received")):
        s.fetch(fetch)
        with pytest.raises(OSError, match=message) as e:
            m.dw_download_raw(URL, REL)
        assert_envelope(e.value, "dw_download_raw")
        assert files_under(s.top) == []


def test_a_gzip_file_that_was_cut_short_is_refused_wherever_the_cut_is(session):
    s = session("producer")
    whole = gzip.compress("\n".join(str(i * 0.37) for i in range(5000)).encode("ascii"), mtime=0)
    for keep in (len(whole) // 2, len(whole) - 2):
        s.fetch(lambda url, path, keep=keep: (Path(path).write_bytes(whole[:keep]), {"bytes": None})[1])
        with pytest.raises(OSError, match="cannot be read to its end"):
            m.dw_download_raw(URL, REL)
    assert files_under(s.top) == []
    s.fetch(lambda url, path: (Path(path).write_bytes(whole), {"bytes": None})[1])
    assert one(m.dw_download_raw(URL, REL))["status"] == "new"


def test_a_gzip_file_of_several_members_is_saved_and_refused_when_it_is_cut_short(session):
    s = session("producer")

    def member(n):
        return gzip.compress("".join(f"{i * 0.37}\n" for i in range(n)).encode("ascii"), mtime=0)

    first, second = member(5000), member(2000)
    whole = first + second + first
    # Cut in the last member, in the bytes that close it, and one byte into
    # the member before it
    for cut in (1, 5, 9, len(first) // 2, len(first) + 1):
        s.fetch(lambda url, path, cut=cut: (Path(path).write_bytes(whole[:-cut]), {"bytes": None})[1])
        with pytest.raises(OSError, match="cannot be read to its end"):
            m.dw_download_raw(URL, REL)
    # One bit of the last member's checksum changed
    damaged = bytearray(whole)
    damaged[-7] ^= 1
    s.fetch(lambda url, path: (Path(path).write_bytes(bytes(damaged)), {"bytes": None})[1])
    with pytest.raises(OSError, match="cannot be read to its end"):
        m.dw_download_raw(URL, REL)
    assert files_under(s.top) == []
    # The whole file, and one that ends with an empty member
    s.fetch(lambda url, path: (Path(path).write_bytes(whole), {"bytes": None})[1])
    got = one(m.dw_download_raw(URL, REL))
    assert got["status"] == "new" and got["bytes"] == len(whole)
    with gzip.open(s.raw / REL, "rt") as f:
        assert sum(1 for _ in f) == 12000
    s.fetch(lambda url, path: (Path(path).write_bytes(whole + gzip.compress(b"", mtime=0)), {"bytes": None})[1])
    assert one(m.dw_download_raw(URL, REL, overwrite=True))["status"] == "replaced"


def test_a_local_address_is_downloaded_as_a_web_address_is_with_its_size_and_date(session, tmp_path):
    s = session("producer", fetch=REAL_FETCH)
    _state.configure(dw_url_allowlist=["^file://"])
    site = tmp_path / "site"
    site.mkdir()
    (site / "a.csv.gz").write_bytes(gz_bytes("a,1"))
    address = (site / "a.csv.gz").as_uri()
    said = REAL_FETCH(address, str(tmp_path / "copy"))
    assert said["bytes"] == (site / "a.csv.gz").stat().st_size
    assert re.fullmatch(r"[A-Z][a-z]{2}, [0-9]{2} [A-Z][a-z]{2} [0-9]{4} [0-9:]{8} GMT", said["last_modified"])
    (tmp_path / "copy").unlink()
    row = one(m.dw_download_raw(address, REL))
    assert row["status"] == "new"
    assert row["sha256"] == sha(site / "a.csv.gz")
    assert row["last_modified"] == said["last_modified"]
    with pytest.raises(OSError, match="could not be downloaded"):
        m.dw_download_raw(address + ".zip", "src/X/b.zip")
    assert not (s.raw / "src/X/b.zip").exists()


def test_zip_and_excel_files_are_checked_by_listing_their_contents(session, tmp_path):
    s = session("producer")

    def zip_of(*names):
        z = tmp_path / ("_".join(n.replace("/", "-").strip("[]") for n in names) + ".zip")
        with zipfile.ZipFile(z, "w") as f:
            for n in names:
                f.writestr(n, "x")
        data = z.read_bytes()
        z.unlink()
        return lambda url, path: (Path(path).write_bytes(data), {"bytes": len(data)})[1]

    s.fetch(zip_of("a.csv"))
    assert one(m.dw_download_raw("https://example.org/a.zip", "src/X/a.zip"))["status"] == "new"
    with pytest.raises(OSError, match="not an Excel file"):
        m.dw_download_raw("https://example.org/a.xlsx", "src/X/a.xlsx")
    s.fetch(zip_of("[Content_Types].xml", "xl/workbook.xml"))
    assert one(m.dw_download_raw("https://example.org/a.xlsx", "src/X/a.xlsx"))["status"] == "new"
    s.fetch(lambda url, path: (Path(path).write_bytes(b"PK" + bytes(40)), {"bytes": None})[1])
    with pytest.raises(OSError, match="cannot be opened"):
        m.dw_download_raw("https://example.org/b.zip", "src/X/b.zip")
    assert not (s.raw / "src/X/b.zip").exists()


@pytest.mark.parametrize("text", ["{ not json", "[1, 2]", '{"metadata": {"downloads": [1, 2]}}'])
def test_a_provenance_file_that_cannot_be_read_stops_the_download(session, text):
    s = session("producer", fetch=fake("a,1"))
    m.dw_download_raw(URL, REL)
    side_of(s.raw).write_text(text, encoding="utf-8")
    with pytest.raises(ValueError, match="provenance file cannot be read") as e:
        m.dw_download_raw(URL, REL)
    assert_envelope(e.value, "dw_download_raw")
    assert side_of(s.raw).read_text(encoding="utf-8") == text   # nothing was written


def test_a_single_download_that_is_not_in_a_list_is_kept_and_so_are_notes(session):
    s = session("producer", fetch=fake("a,1"))
    m.dw_download_raw(URL, REL)
    p = json.loads(side_of(s.raw).read_text(encoding="utf-8"))
    p["note"] = "checked by hand"
    p["z_copy"] = {"copied_by": "a reviewer"}
    p["metadata"]["downloads"] = p["metadata"]["downloads"][0]
    side_of(s.raw).write_text(json.dumps(p), encoding="utf-8")
    m.dw_download_raw(URL, REL)
    p = json.loads(side_of(s.raw).read_text(encoding="utf-8"))
    assert p["note"] == "checked by hand"
    assert "z_copy" not in p      # the mark of a review's copy: this file is the producer's
    assert [x["status"] for x in p["metadata"]["downloads"]] == ["new", "same"]
    assert list(p)[-1] == "metadata"


def test_a_date_the_server_does_not_give_stays_unknown(session):
    s = session("producer", fetch=fake("a,1", last_modified=None))
    assert one(m.dw_download_raw(URL, REL))["last_modified"] is None
    assert downloads(s.raw)[0]["last_modified"] is None


# ---- who may download, from where, to where -----------------------------------

def test_reviewer_mode_downloads_into_the_sandbox_and_says_whether_the_file_is_the_deposits(session):
    s = session("reviewer", fetch=fake("a,1"))
    assert one(m.dw_download_raw(URL, REL))["same_as_deposit"] is None   # the deposit does not have it
    (s.canonical / REL).parent.mkdir(parents=True)
    (s.canonical / REL).write_bytes(gz_bytes("a,1"))
    r = one(m.dw_download_raw(URL, REL, fill_z="none"))
    assert (r["same_as_deposit"], r["z"]) == (True, "missing")
    (s.canonical / REL).write_bytes(gz_bytes("a,2"))
    was = sha(s.canonical / REL)
    assert one(m.dw_download_raw(URL, REL))["same_as_deposit"] is False
    # nothing of the reviewer's reaches the deposit or Z: (test_dw_review_z.py
    # has the copy of the deposit's file that a review adds)
    assert sha(s.canonical / REL) == was
    assert not side_of(s.canonical).exists()
    assert files_under(s.z) == []
    assert json.loads(side_of(s.raw).read_text(encoding="utf-8"))["dw_mode"] == "reviewer"


def test_a_reviewer_cannot_download_into_the_deposit(session):
    s = session("reviewer")
    _state.configure(teamsRawData=str(s.canonical))
    with pytest.raises(PermissionError, match="does not download into the deposit") as e:
        m.dw_download_raw(URL, REL)
    assert_envelope(e.value, "dw_download_raw")
    assert files_under(s.top) == []


def test_producer_mode_also_copies_to_z_and_stops_when_z_differs(session):
    s = session("producer", fetch=fake("a,1"))
    m.dw_download_raw(URL, REL)
    assert (s.z / REL).exists() and side_of(s.z).exists()
    assert sha(s.z / REL) == sha(s.raw / REL)
    (s.z / REL).write_bytes(gz_bytes("other"))
    (s.raw / REL).unlink()
    with pytest.raises(FileExistsError, match="Z:"):
        m.dw_download_raw(URL, REL)
    assert not (s.raw / REL).exists()


def test_when_only_z_fails_the_file_is_saved_with_its_provenance_and_the_user_is_told(session):
    s = session("producer", fetch=fake("a,1"))
    # A folder in the place of the temporary copy: nothing can be written there.
    block = s.z / (REL + ".part")
    block.mkdir(parents=True)
    with pytest.warns(UserWarning, match="copy to Z: failed"):
        r = m.dw_download_raw(URL, REL)
    assert one(r)["status"] == "new"
    p = json.loads(side_of(s.raw).read_text(encoding="utf-8"))
    assert p["sha256"] == sha(s.raw / REL)
    block.rmdir()
    assert one(m.dw_download_raw(URL, REL))["status"] == "same"   # the next call completes Z:
    assert sha(s.z / REL) == p["sha256"]
    assert json.loads(side_of(s.raw).read_text(encoding="utf-8"))["written_at"] == p["written_at"]


def test_the_downloads_recorded_in_only_one_of_the_two_places_are_kept(session):
    s = session("producer", fetch=fake("a,1"))
    m.dw_download_raw(URL, REL)
    side_of(s.raw).unlink()     # the raw data folder lost its record; Z: has it
    m.dw_download_raw(URL, REL)
    assert [x["status"] for x in downloads(s.raw)] == ["new", "same"]


def test_an_address_that_the_session_does_not_allow_is_not_downloaded(session):
    s = session("producer")
    with pytest.raises(PermissionError, match="not in `dw_url_allowlist`") as e:
        m.dw_download_raw("https://example.com/a.csv.gz", REL)
    assert_envelope(e.value, "dw_download_raw")
    _state.configure(dw_url_allowlist=[])
    with pytest.raises(PermissionError, match="not in `dw_url_allowlist`"):
        m.dw_download_raw(URL, REL)
    assert files_under(s.top) == []


@pytest.mark.parametrize("place", ["../a.csv.gz", "src/../../a.csv.gz", "src\\..\\..\\a.csv.gz", "/a.csv.gz",
                                   "C:/a.csv.gz", "~/a.csv.gz"])
def test_a_place_outside_the_raw_data_folder_is_refused(session, place):
    s = session("producer")
    with pytest.raises(ValueError, match="must be inside the raw data folder") as e:
        m.dw_download_raw(URL, place)
    assert_envelope(e.value, "dw_download_raw")
    assert files_under(s.top) == []


def test_a_type_of_file_that_cannot_be_checked_and_a_call_that_is_not_complete_are_refused(session):
    session("producer")
    for args, kwargs, message in (
            (("https://example.org/a.csv", "src/X/a.csv"), {}, "cannot be checked"),
            (("ftp://example.org/a.csv.gz", REL), {}, "`url` must be one address"),
            ((URL, [REL, REL]), {}, "`rel_path` must be one path"),
            ((URL, REL), {"vintage": 2024}, "`vintage`"),
            ((URL, REL), {"overwrite": None}, "`overwrite`")):
        with pytest.raises(ValueError, match=message) as e:
            m.dw_download_raw(*args, **kwargs)
        assert_envelope(e.value, "dw_download_raw")
    _state.configure(teamsRawData=None)
    with pytest.raises(ValueError, match="is not set") as e:
        m.dw_download_raw(URL, REL)
    assert_envelope(e.value, "dw_download_raw")


# ---- a list of files, and its manifest ------------------------------------------

FILES = pd.DataFrame({"key": ["a", "b", "c"],
                      "url": [f"https://example.org/{k}.csv.gz" for k in "abc"],
                      "rel_path": [f"src/X/{k}.csv.gz" for k in "abc"]})


def by_address(url, path):
    """The text of each file is its address, so each file is different."""
    return fake(url)(url, path)


def manifest_of(s) -> dict:
    found = list(s.records.rglob("download.json"))
    assert len(found) == 1
    return json.loads(found[0].read_text(encoding="utf-8"))


def test_a_list_downloads_all_its_files_and_returns_one_row_for_each(session):
    s = session("producer", fetch=by_address)
    r = m.dw_download_files(FILES, sector="src", vintage="2024")
    assert r["key"].tolist() == ["a", "b", "c"]
    assert r["status"].tolist() == ["new"] * 3
    assert all((s.raw / p).exists() for p in FILES["rel_path"])
    assert r.attrs["record"] is None    # the session sets no records folder
    p = json.loads((s.raw / "src/X/b.csv.gz.provenance.json").read_text(encoding="utf-8"))
    assert p["vintage"] == "2024"
    # A list of dictionaries is a list of files too
    again = m.dw_download_files(FILES.to_dict("records"), sector="src")
    assert again["status"].tolist() == ["same"] * 3


def test_the_permission_to_replace_is_given_file_by_file(session):
    s = session("producer", fetch=by_address)
    m.dw_download_files(FILES, sector="src")
    s.fetch(lambda url, path: fake(url + " corrected")(url, path))
    with pytest.raises(RuntimeError, match="2 of 3 files failed") as e:
        m.dw_download_files(FILES, sector="src", overwrite=["b"])
    msg = assert_envelope(e.value, "dw_download_files")
    assert re.search(r"a: .*is different", msg)
    assert sha(s.raw / "src/X/b.csv.gz") == sha_of("https://example.org/b.csv.gz corrected")
    assert sha(s.raw / "src/X/a.csv.gz") == sha_of("https://example.org/a.csv.gz")
    with pytest.raises(ValueError, match="not in the list") as e:
        m.dw_download_files(FILES, sector="src", overwrite=["z"])
    assert_envelope(e.value, "dw_download_files")


def test_a_download_leaves_a_manifest_with_every_file_of_the_list(session):
    s = session("reviewer", records=True, fetch=by_address)
    r = m.dw_download_files(FILES, sector="src", vintage="2024")
    man = manifest_of(s)
    record = r.attrs["record"]
    assert re.search(r"records/src/runs/[0-9]{8}T[0-9]{6}Z_reviewer_bob/download\.json$", record.replace("\\", "/"))
    assert man["format"] == "dw_download.record/1"
    assert {k: man[k] for k in ("sector", "vintage", "mode", "user", "files_listed", "files_failed")} == {
        "sector": "src", "vintage": "2024", "mode": "reviewer", "user": "bob", "files_listed": 3, "files_failed": 0}
    assert man["run"] == Path(record).parent.name
    assert list(man) == ["format", "run", "started", "finished", "sector", "vintage", "mode", "user", "branch",
                         "commit", "toolkit", "files_listed", "files_failed", "files"]
    assert [x["key"] for x in man["files"]] == ["a", "b", "c"]
    assert [x["file"] for x in man["files"]] == FILES["rel_path"].tolist()
    assert [x["sha256"] for x in man["files"]] == r["sha256"].tolist()
    assert list(man["files"][0]) == ["key", "file", "url", "status", "bytes", "sha256", "last_modified",
                                     "same_as_deposit", "z", "z_filled_by"]
    # No path of this computer is in the manifest
    text = Path(record).read_text(encoding="utf-8")
    assert str(s.top) not in text and str(s.top).replace("\\", "/") not in text


def test_the_manifest_is_written_when_a_file_fails_and_says_which_and_why(session):
    def fetch(url, path):
        if "/b." in url:
            raise OSError("the server answered 503")
        return by_address(url, path)
    s = session("reviewer", records=True, fetch=fetch)
    with pytest.raises(RuntimeError, match="1 of 3 files failed") as e:
        m.dw_download_files(FILES, sector="src")
    msg = assert_envelope(e.value, "dw_download_files")
    assert re.search(r"Manifest: .*download\.json", msg)
    man = manifest_of(s)
    assert man["files_failed"] == 1
    assert [x["status"] for x in man["files"]] == ["new", "failed", "new"]
    assert "503" in man["files"][1]["error"]
    assert (s.raw / "src/X/a.csv.gz").exists() and (s.raw / "src/X/c.csv.gz").exists()


def test_each_download_has_a_manifest_of_its_own_and_a_reviewers_stays_on_the_computer(session):
    s = session("reviewer", records=True, fetch=by_address)
    first = m.dw_download_files(FILES, sector="src").attrs["record"]
    was = Path(first).read_text(encoding="utf-8")
    second = m.dw_download_files(FILES, sector="src").attrs["record"]
    assert first != second
    assert Path(first).read_text(encoding="utf-8") == was
    assert [x["status"] for x in json.loads(Path(second).read_text(encoding="utf-8"))["files"]] == ["same"] * 3
    assert not (s.top / "deposit" / "records").exists()
    assert not (s.top / "z" / "records").exists()


def test_a_producers_manifest_is_copied_to_the_shared_stores_where_it_is_never_replaced(session):
    s = session("producer", records=True, fetch=by_address)
    r = m.dw_download_files(FILES, sector="src")
    record = Path(r.attrs["record"])
    for store in ("deposit", "z"):
        copy = s.top / store / "records" / "src" / "runs" / record.parent.name / "download.json"
        assert copy.read_text(encoding="utf-8") == record.read_text(encoding="utf-8")
    # A folder that a store has is never written into
    copy.write_text("kept", encoding="utf-8")
    dl._mirror(str(s.records).replace("\\", "/"), str(record.parent).replace("\\", "/"), False)
    assert copy.read_text(encoding="utf-8") == "kept"


def test_a_list_that_cannot_be_used_is_refused_before_anything_is_downloaded(session):
    s = session("producer")
    for files, kwargs, message in (
            (FILES.iloc[0:0], {"sector": "src"}, "`files` must have"),
            (FILES[["key", "url"]], {"sector": "src"}, "`files` must have"),
            (pd.concat([FILES, FILES.iloc[[0]]]), {"sector": "src"}, "twice"),
            (FILES, {"sector": "a/b"}, "`sector` must be one name"),
            (FILES, {"sector": "src", "vintage": 2024}, "`vintage`")):
        with pytest.raises(ValueError, match=message) as e:
            m.dw_download_files(files, **kwargs)
        assert_envelope(e.value, "dw_download_files")
    assert files_under(s.top) == []


def test_a_records_folder_that_is_not_one_name_stops_before_anything_is_downloaded(session):
    s = session("producer", records=True)
    _state.dw_records_dir = ["a", "b"]
    with pytest.raises(ValueError, match="nothing was downloaded") as e:
        m.dw_download_files(FILES, sector="src")
    assert_envelope(e.value, "dw_download_files")
    assert [p for p in files_under(s.top)] == []
