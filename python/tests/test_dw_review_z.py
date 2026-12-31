"""The copy on Z: of a file that a reviewer's run reproduces (#663).

Python port of r/tests/testthat/test-dw_review_z.R. Every root is a temporary
folder; conftest.py restores the session state after each test.
"""

from __future__ import annotations

import gzip
import hashlib
import json
import re
import shutil
import warnings
from pathlib import Path

import pandas as pd
import pytest
import yaml

import cso_toolkit as m
from cso_toolkit import _state

DF = pd.DataFrame({"ISO3": ["AAA", "BBB"], "V": [1.5, 2.5]})


def side(f: Path) -> Path:
    return Path(f"{f}.provenance.json")


def tree(root: Path) -> dict:
    return {str(f): hashlib.sha256(f.read_bytes()).hexdigest() for f in root.rglob("*") if f.is_file()}


class Project:
    """A deposit made by the producer "alice", with its copies on Z:, and then
    a reviewer's session of "bob". The Teams root has a "(" in its name."""

    def __init__(self, d: Path, monkeypatch) -> None:
        self.dir, self.root, self.z_root = d, d / "Teams (CSO)", d / "z"
        for f in (self.root / "01/wrk", self.root / "01/raw", self.z_root, d / "sand/wrk", d / "sand/raw"):
            f.mkdir(parents=True)
        for name in ("CSO_USER_ID", "CSO_RUN_DIR"):
            monkeypatch.delenv(name, raising=False)
        monkeypatch.setenv("USERNAME", "alice")
        _state.configure(dw_mode="producer", teamsFolder=str(self.root), teamsFolderCanonical=str(self.root),
                         teamsWrkData=str(self.root / "01/wrk"), teamsWrkDataCanonical=str(self.root / "01/wrk"),
                         teamsRawData=str(self.root / "01/raw"), teamsRawDataCanonical=str(self.root / "01/raw"),
                         dwZDrive=str(self.z_root), dw_z_available=True, dw_records_dir=str(d / "records"),
                         rootFolder=str(d), dw_verbose=False)
        rel = "01/wrk/s1/v 1/x.csv"
        self.teams, self.z = self.root / rel, self.z_root / rel
        self.mine = d / "sand/wrk/s1/v 1/x.csv"
        m.dw_save(DF, str(self.teams), isid=["ISO3"])
        monkeypatch.setenv("USERNAME", "bob")
        _state.configure(dw_mode="reviewer", teamsWrkData=str(d / "sand/wrk"), teamsRawData=str(d / "sand/raw"))

    def review(self, x: pd.DataFrame = DF, **kwargs):
        """Save as the reviewer: the codes raised, the file's ``z`` in the
        review file, and the verdict."""
        with warnings.catch_warnings(record=True) as caught:
            warnings.simplefilter("always")
            m.dw_save(x, str(self.mine), isid=["ISO3"], **kwargs)
        codes = [c for w in caught for c in re.findall(r"REVIEW_[A-Z_]+", str(w.message))[:1]]
        y = yaml.safe_load((self.dir / "records/s1/review.yml").read_text(encoding="utf-8"))
        return codes, y["files"]["v 1/x.csv"]["z"], y["verdict"]


@pytest.fixture
def p(tmp_path, monkeypatch):
    return Project(tmp_path, monkeypatch)


def test_a_file_that_z_has_too_is_the_same_and_nothing_is_written_there(p):
    was = {**tree(p.root), **tree(p.z_root)}
    assert p.review() == ([], {"status": "same", "filled_by": None}, "reproduces")
    assert {**tree(p.root), **tree(p.z_root)} == was


def test_a_file_that_is_not_on_z_is_added_from_the_deposit_with_a_mark(p):
    shutil.rmtree(p.z_root / "01")
    was = tree(p.root)
    filled = {"status": "filled", "filled_by": "bob"}
    assert p.review() == (["REVIEW_Z_FILLED"], filled, "reproduces")
    assert p.z.read_bytes() == p.teams.read_bytes()
    assert tree(p.root) == was
    assert not list(p.z_root.rglob("*.tmp"))

    new, old = (json.loads(side(f).read_text(encoding="utf-8")) for f in (p.z, p.teams))
    mark = new.pop("z_copy")
    assert list(mark) == ["what", "reason", "copied_by", "copied_at", "dw_mode", "agent", "copied_from", "file", "sha256",
                          "review", "reviewed_sha256", "code_commit", "run", "method", "written_with"]
    assert {k: mark[k] for k in ("reason", "copied_by", "dw_mode", "file", "review", "method")} == {
        "reason": "not found on Z:", "copied_by": "bob", "dw_mode": "reviewer", "file": "01/wrk/s1/v 1/x.csv",
        "review": "same", "method": "dw_save"}
    assert mark["sha256"] == hashlib.sha256(p.z.read_bytes()).hexdigest()
    assert list(mark["written_with"]) == ["language", "version", "toolkit"]
    # The producer's fields keep their text.
    assert new == old
    a, b = (side(f).read_text(encoding="utf-8").splitlines() for f in (p.teams, p.z))
    assert b[: len(a) - 2] == a[: len(a) - 2]

    # A second review: the same entry, from the mark; no code, and nothing
    # written but the report, which says when.
    was = tree(p.dir)
    assert p.review() == ([], filled, "reproduces")
    changes = (str(p.mine), str(p.dir / "records" / "s1" / "report_reviewer.md"))
    assert {k: v for k, v in tree(p.dir).items() if not k.startswith(changes)} == {
        k: v for k, v in was.items() if not k.startswith(changes)}


def test_a_missing_record_is_added_alone_and_a_file_with_no_record_gets_the_mark_only(p):
    side(p.z).unlink()
    assert p.review()[0] == ["REVIEW_Z_FILLED"]
    assert json.loads(side(p.z).read_text(encoding="utf-8"))["z_copy"]["reason"] == "record not found on Z:"
    for f in (side(p.teams), p.z, side(p.z)):
        f.unlink()
    assert p.review()[1]["status"] == "filled"
    assert list(json.loads(side(p.z).read_text(encoding="utf-8"))) == ["z_copy"]
    assert p.review()[1]["status"] == "filled"


def test_another_file_or_record_on_z_is_reported_and_never_replaced(p):
    p.z.write_text("other\n", encoding="utf-8")
    was = p.z.read_bytes()
    assert p.review() == (["REVIEW_Z_DIFFERS"], {"status": "differs", "filled_by": None}, "reproduces")
    assert p.z.read_bytes() == was
    # The same file with another record, and a record without its file.
    shutil.copyfile(p.teams, p.z)
    side(p.z).write_text(side(p.z).read_text(encoding="utf-8").replace("alice", "carol"), encoding="utf-8")
    assert p.review()[0] == ["REVIEW_Z_DIFFERS"]
    p.z.unlink()
    assert p.review()[0] == ["REVIEW_Z_DIFFERS"]
    assert not p.z.exists()


def test_nothing_is_added_when_told_so_when_z_is_away_or_when_the_file_is_not_reproduced(p):
    shutil.rmtree(p.z_root / "01")
    assert p.review(fill_z="none")[:2] == ([], {"status": "missing", "filled_by": None})
    _state.configure(dw_fill_z="none")
    assert p.review()[1]["status"] == "missing"
    _state.configure(dw_fill_z="all")
    codes, z, verdict = p.review(DF.assign(V=DF["V"] + 1))
    assert (z["status"], verdict) == ("not checked", "differs")
    _state.configure(dw_z_available=False)
    assert p.review()[1]["status"] == "not checked"
    _state.configure(dwZDrive=None, dw_z_available=None)
    assert p.review()[1]["status"] == "no Z:"
    assert tree(p.z_root) == {}
    with pytest.raises(ValueError, match='Unknown fill_z "yes"'):
        p.review(fill_z="yes")
    _state.configure(dw_fill_z="yes")
    with pytest.raises(ValueError, match='Unknown dw_fill_z "yes"'):
        p.review()


def test_a_copy_that_fails_warns_and_a_deposit_that_is_not_its_records_is_not_copied(p):
    shutil.rmtree(p.z_root / "01")
    (p.z_root / "01").write_text("a file where the folder should be", encoding="utf-8")
    codes, z, verdict = p.review()
    assert (codes, z["status"], verdict) == (["REVIEW_Z_NOT_FILLED"], "missing", "reproduces")
    (p.z_root / "01").unlink()
    # The record says the reviewer's hash, but the file was changed afterwards.
    p.teams.write_text("changed by hand\n", encoding="utf-8")
    assert p.review()[0] == ["REVIEW_Z_NOT_FILLED"]
    assert not p.z.exists()


def test_a_download_is_added_too_and_a_producers_save_removes_the_mark(p):
    site, raw = p.dir / "site", p.root / "01/raw/src"
    site.mkdir()
    raw.mkdir()
    (site / "a.csv.gz").write_bytes(gzip.compress(b"x,y\n"))
    shutil.copyfile(site / "a.csv.gz", raw / "a.csv.gz")
    _state.configure(dw_url_allowlist=["^file://"])
    with pytest.warns(UserWarning, match="REVIEW_Z_FILLED"):
        r = m.dw_download_raw((site / "a.csv.gz").as_uri(), "src/a.csv.gz")
    assert r.loc[0, ["same_as_deposit", "z", "z_filled_by"]].tolist() == [True, "filled", "bob"]
    assert json.loads(side(p.z_root / "01/raw/src/a.csv.gz").read_text(encoding="utf-8"))["z_copy"]["method"] == "dw_download_raw"

    shutil.rmtree(p.z_root / "01/wrk")
    assert p.review()[0] == ["REVIEW_Z_FILLED"]
    _state.configure(dw_mode="producer")
    m.dw_save(DF, str(p.teams), isid=["ISO3"], overwrite=True, force=True)
    assert "z_copy" not in json.loads(side(p.z).read_text(encoding="utf-8"))
    assert side(p.z).read_bytes() == side(p.teams).read_bytes()


def test_the_producers_report_says_what_was_saved_and_a_report_never_stops_a_save(p):
    p = p
    folder = p.dir / "records/s1"
    e = yaml.safe_load((folder / "produced.yml").read_text(encoding="utf-8"))["files"]["v 1/x.csv"]
    assert [e[k] for k in ("saved_by", "changed", "deposit", "z", "keys")] == ["alice", "first deposit", "in place", "in place", "ISO3"]
    assert e["sha256"] == hashlib.sha256(p.teams.read_bytes()).hexdigest()
    report = folder / "report_producer.md"
    before = report.read_bytes()
    assert b"**Files:** 1 saved; 1 in place in the deposit and on Z:, 0 not\n" in before
    # the reviewer's save writes its own report and leaves the producer's
    p.review()
    assert (folder / "report_reviewer.md").exists()
    assert report.read_bytes() == before

    # a save outside the working data keeps no entry
    _state.configure(dw_mode="producer", teamsWrkData=str(p.root / "01/wrk"), teamsRawData=str(p.root / "01/raw"))
    m.dw_save(DF, str(p.root / "01/raw/s9/r.csv"))
    assert not (p.dir / "records/s9").exists()

    # an entry that is not of this format is dropped, and the rest is kept
    f = folder / "produced.yml"
    f.write_text(f.read_text(encoding="utf-8") + '  "odd.csv":\n    saved_by: "x"\n', encoding="utf-8")
    m.dw_save(DF, str(p.teams.with_name("y.csv")), isid=["ISO3"])
    assert list(yaml.safe_load(f.read_text(encoding="utf-8"))["files"]) == ["v 1/x.csv", "v 1/y.csv"]

    # the folder for records cannot be made: a warning with a code, and the file is saved
    (p.dir / "shut").write_text("a file", encoding="utf-8")
    _state.configure(dw_records_dir=str(p.dir / "shut"))
    m.dw_warnings(clear=True)
    with warnings.catch_warnings():
        warnings.simplefilter("ignore")
        m.dw_save(DF, str(p.teams.with_name("w.csv")), isid=["ISO3"])
    assert list(m.dw_warnings(clear=True)["code"]) == ["REPORT_NOT_WRITTEN"]
    assert p.z.with_name("w.csv").exists()


def test_a_file_only_read_is_listed_or_added_with_fill_z_all_and_a_read_never_stops_for_it(p):
    shutil.rmtree(p.z_root / "01")
    listed = p.dir / "records/s1/reads.yml"

    def use(**kwargs) -> list:
        m.dw_warnings(clear=True)
        with warnings.catch_warnings():
            warnings.simplefilter("ignore")
            assert len(m.dw_use(str(p.mine), verify_z=False, **kwargs)) == 2
        return list(m.dw_warnings(clear=True)["code"])

    # a folder for records that cannot be used is said only with a file to list
    _state.configure(dw_records_dir="records", rootFolder=None)
    assert use() == ["REVIEW_NO_FOLDER"]
    assert use(fill_z="all") == ["REVIEW_Z_FILLED", "REVIEW_NO_FOLDER"]
    assert use() == []
    p.z.unlink()
    side(p.z).unlink()
    _state.configure(dw_records_dir=str(p.dir / "records"))
    assert use() == []
    entry = yaml.safe_load(listed.read_text(encoding="utf-8"))["files"]["01/wrk/s1/v 1/x.csv"]
    assert (entry["z"], entry["filled_by"], entry["record"], entry["producer"], entry["publisher"]) == ("missing", None, "found", None, None)
    assert entry["reviewer"].startswith("bob, ") and len(entry["sha256"]) == 64
    assert not p.z.exists()
    # a staged copy is still a file that the run only reads
    staged = Path(f"{p.mine}.staged.json")
    assert use(stage=True, fill_z="all") == ["REVIEW_Z_FILLED"]
    assert staged.exists()
    mark = json.loads(side(p.z).read_text(encoding="utf-8"))["z_copy"]
    assert (mark["review"], mark["method"], mark["reviewed_sha256"]) == ("not reproduced", "dw_use", None)
    # for one that the run writes itself, what Z: has is not looked at
    for f in (p.mine, staged, p.z, side(p.z)):
        f.unlink()
    assert p.review(DF.assign(V=DF["V"] + 1))[1]["status"] == "not checked"
    assert use(fill_z="all") == []
    assert not p.z.exists()
    entry = yaml.safe_load(listed.read_text(encoding="utf-8"))["files"]["01/wrk/s1/v 1/x.csv"]
    assert (entry["z"], entry["filled_by"], entry["record"]) == (None, None, "found")
    with pytest.raises(ValueError, match="Unknown fill_z"):
        m.dw_use(str(p.mine), fill_z="yes")
    # the list cannot be written: a code, and the file is read
    p.mine.unlink()
    (p.dir / "shut").write_text("a file", encoding="utf-8")
    _state.configure(dw_records_dir=str(p.dir / "shut"))
    assert use() == ["USE_RECORD_NOT_WRITTEN"]
    # the same for a producer's read, which looks at nothing on Z:
    _state.configure(dw_mode="producer")
    assert use() == ["USE_RECORD_NOT_WRITTEN"]
    _state.configure(dw_records_dir=str(p.dir / "records"))
    assert use() == []
    assert not p.z.exists()


# dw_replace_z(), #680. The parity case replace_z compares the answers of the
# three languages for each situation; here, what a user reads and what follows.
def old_on_z(p):
    """The producer saved a new version while Z: was away: Z: has the old one."""
    r = json.loads(side(p.z).read_text(encoding="utf-8"))
    p.z.write_bytes(b"ISO3,V\nAAA,9\n")
    r.update(written_at="2026-12-01T10:00:00Z", sha256=hashlib.sha256(p.z.read_bytes()).hexdigest())
    side(p.z).write_text(json.dumps(r), encoding="utf-8")


def publish(p):
    _state.configure(dw_mode="publisher")
    try:
        with warnings.catch_warnings():
            warnings.simplefilter("ignore")
            return m.dw_publish(str(p.teams), "IND", "2026", "s1", verbose=False)
    finally:
        _state.configure(dw_mode="reviewer")


def test_dw_replace_z_keeps_the_old_copy_and_a_review_and_dw_publish_then_agree(p, capsys):
    old_on_z(p)
    assert p.review()[0] == ["REVIEW_Z_DIFFERS"]
    with pytest.raises(Exception, match="different versions"):
        publish(p)
    was = p.z.read_bytes(), side(p.z).read_bytes()
    deposit = tree(p.root)
    # The words of the plan, and nothing written.
    m.dw_replace_z(p.mine, dry_run=True, verbose=True)
    out = capsys.readouterr()
    assert "would be replaced (older than the deposit's file). Nothing was written" in out.out + out.err
    assert (p.z.read_bytes(), side(p.z).read_bytes()) == was
    x = m.dw_replace_z(p.mine, verbose=False)
    assert x["status"] == "replaced"
    assert p.z.read_bytes() == p.teams.read_bytes()
    kept = p.z.parent / x["kept_as"]
    assert (kept.read_bytes(), side(kept).read_bytes()) == was
    assert tree(p.root) == deposit
    mark = json.loads(side(p.z).read_text(encoding="utf-8"))["z_copy"]
    assert list(mark) == ["what", "reason", "copied_by", "copied_at", "dw_mode", "agent", "copied_from", "file", "sha256",
                          "review", "reviewed_sha256", "code_commit", "run", "method", "written_with", "replaced_sha256",
                          "replaced_at", "kept_as"]
    assert {k: mark[k] for k in ("copied_by", "review", "method", "kept_as")} == {
        "copied_by": "bob", "review": "not reproduced", "method": "dw_replace_z", "kept_as": x["kept_as"]}
    assert p.review()[:2] == ([], {"status": "filled", "filled_by": "bob"})
    publish(p)


@pytest.mark.parametrize("what", ["keep", "make"])
def test_a_copy_that_dw_replace_z_cannot_keep_or_make_leaves_z_as_it_was(p, what):
    old_on_z(p)
    was = p.z.read_bytes(), side(p.z).read_bytes()
    # A file where the folder of kept copies goes; a folder where the copy is made.
    if what == "keep":
        (p.z.parent / "_superseded").write_text("x", encoding="utf-8")
    else:
        Path(f"{p.z}.tmp").mkdir()
    with pytest.raises(Exception, match=r"(?s)was not replaced.*\n Why: .*\n Fix: check that Z: can be written to"):
        m.dw_replace_z(p.teams, verbose=False)
    assert (p.z.read_bytes(), side(p.z).read_bytes()) == was


def test_what_dw_replace_z_refuses_says_what_is_wrong_and_what_to_do(p):
    old_on_z(p)
    side(p.z).unlink()
    says = (r"(?s)no record that says how old it is.*Teams: \d+ bytes, changed .*, SHA-256 [0-9a-f]{64}, saved "
            r".*Z: \d+ bytes, changed .*no_record=True")
    with pytest.raises(ValueError, match=says):
        m.dw_replace_z(p.teams)
    with pytest.raises(TypeError):
        m.dw_replace_z(p.teams, True)
    with pytest.raises(TypeError):
        m.dw_replace_z(p.teams, norecord=True)
    for path, words in (("", "one file"), (p.teams.parent, "is a folder"), (p.dir / "x.csv", "no place in the deposit")):
        with pytest.raises(ValueError, match=words):
            m.dw_replace_z(path)
    _state.configure(dw_mode="producer")
    with pytest.raises(PermissionError, match="Only a reviewer's session does this, and this one is a producer's"):
        m.dw_replace_z(p.teams, no_record=True)
    assert not (p.z.parent / "_superseded").exists()
