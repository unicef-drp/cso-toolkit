"""The reviewer's check of dw_save(): the file just written, against the
deposited file of the same place, and the review file that keeps the result.

Python port of r/tests/testthat/test-dw_review.R. Every root is a temporary
folder; conftest.py restores the session state after each test.
"""

from __future__ import annotations

import hashlib
import os
import re
import shutil
import warnings
from pathlib import Path

import pandas as pd
import pytest
import yaml

import cso_toolkit as m
from cso_toolkit import _state, dw_review

DF = pd.DataFrame({"REF_AREA": ["AAA", "BBB", "CCC"], "TIME_PERIOD": [2020, 2020, 2020],
                   "OBS_VALUE": [1.5, 2.5, 3.5]})
KEYS = ["REF_AREA", "TIME_PERIOD"]


class Project:
    """A project with a sandbox, a deposit and a folder for review files.

    The deposit is filled by :meth:`deposit`, as the user "alice"; the
    reviewer is "bob".
    """

    def __init__(self, root: Path) -> None:
        self.root = root
        self.sandbox = root / "sandbox"
        self.canon = root / "deposit"
        self.review = root / "review"
        self.sandbox.mkdir()
        self.canon.mkdir()

    def deposit(self, x: pd.DataFrame, rel: str, isid=KEYS, user: str = "alice") -> Path:
        """Put a file into the deposit with its provenance record, as a
        producer's dw_save() leaves it: written to a folder that is nobody's
        sandbox, then copied."""
        dest = self.canon / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.root / "made" / Path(rel).name
        tmp.parent.mkdir(exist_ok=True)
        mode, name = _state.dw_mode, os.environ.get("USERNAME")
        _state.dw_mode, os.environ["USERNAME"] = "producer", user
        try:
            m.dw_save(x, str(tmp), isid=isid, overwrite=True, force=True,
                      allow_canonical_write=True)
        finally:
            _state.dw_mode = mode
            os.environ["USERNAME"] = name
        shutil.copyfile(tmp, dest)
        shutil.copyfile(f"{tmp}.provenance.json", f"{dest}.provenance.json")
        return dest

    def save(self, x: pd.DataFrame, rel: str, **kwargs) -> str:
        return m.dw_save(x, str(self.sandbox / rel), **kwargs)

    def of(self, folder: str, dir_: Path = None) -> dict:
        return yaml.safe_load(((dir_ or self.review) / folder / "review.yml").read_text(encoding="utf-8"))


@pytest.fixture
def p(tmp_path, monkeypatch):
    project = Project(tmp_path)
    monkeypatch.setenv("USERNAME", "bob")
    _state.configure(dw_mode="reviewer", teamsWrkData=str(project.sandbox),
                     teamsWrkDataCanonical=str(project.canon), rootFolder=str(tmp_path),
                     dw_records_dir="review", dw_verbose=False, dw_debug=False)
    return project


def sha(f) -> str:
    return hashlib.sha256(Path(f).read_bytes()).hexdigest()


def test_the_reviewers_report_says_what_the_review_file_says_and_when(p):
    for f in ("a.csv", "b.csv", "later.csv", "v1/old.csv"):
        p.deposit(DF, f"gn/{f}")
    p.save(DF, "gn/a.csv", isid=KEYS)
    p.save(DF.assign(OBS_VALUE=DF["OBS_VALUE"] + 1), "gn/b.csv", isid=KEYS)
    p.save(DF, "gn/new.csv", isid=KEYS)
    files = p.of("gn")["files"]
    at = max(files[k]["deposited"]["at"] for k in ("a.csv", "b.csv"))
    raw = (p.review / "gn" / "report_reviewer.md").read_bytes()
    assert b"\r" not in raw
    x = raw.decode("utf-8").split("\n")
    assert re.fullmatch(r"> - \*\*Reviewed by:\*\* bob, \d{4}-\d\d-\d\dT[0-9:]{8}Z", x.pop(3))
    assert x == [
        "# Reviewer's report: gn", "",
        f"> - **Produced by:** alice, {at}",
        "> - **Mode:** reviewer", "",
        "**Verdict:** differs", "",
        "**Copies on Z:** the project names no Z:", "",
        "| File | Result | Rows added | Rows removed | Rows changed | In the deposit | On Z: | Added to Z: by |",
        "|---|---|---|---|---|---|---|---|",
        "| a.csv | same |  |  |  | yes | no Z: |  |",
        "| b.csv | differs | 0 | 0 | 3 | yes | not checked |  |",
        "| new.csv | not deposited |  |  |  | no | not checked |  |", "",
        "## Not rerun, or not covered", "",
        "- later.csv: in the deposit, not rerun.",
        "- v1: not covered by this review.", "",
        "## Only read, and not complete on Z:", "", "Nothing.", "",
        "## Added to Z:", "", "Nothing.", "",
        "## Not confirmed", "", "Nothing.", "",
        "## For the producer to settle", "",
        "- b.csv: it differs from the deposit; 0 rows added, 0 removed, 3 changed.",
        "- new.csv: it is not in the deposit.", "",
        "## Files read", "", "Nothing.", ""]


def test_same_file_names_the_producer_and_the_reviewer(p):
    p.deposit(DF, "gn/a.csv")
    p.save(DF, "gn/a.csv", isid=KEYS)
    y = p.of("gn")
    assert y["verdict"] == "reproduces"
    assert list(y["files"]) == ["a.csv"]
    e = y["files"]["a.csv"]
    assert e["status"] == "same"
    assert e["producer"] == "alice"
    assert e["reviewer"] == "bob"
    assert e["deposited"]["sha256"] == sha(p.canon / "gn" / "a.csv")
    assert e["reviewed"]["sha256"] == e["deposited"]["sha256"]
    assert (e["deposited"]["rows"], e["reviewed"]["rows"]) == (3, 3)
    assert "rows" not in e
    assert y["not_rerun"] == []

    # the file, byte for byte: the deposit's date only, no path, LF line ends
    assert re.fullmatch(r"\d{4}-\d\d-\d\dT[0-9:]{8}Z", e["deposited"]["at"])
    sh = e["deposited"]["sha256"]
    file = p.review / "gn" / "review.yml"
    before = file.read_bytes()
    assert before == "\n".join([
        "# Review of gn: does a reviewer's run give the deposited files?",
        "# Written by dw_save() in reviewer mode, one entry per file it wrote. Do not edit.",
        "verdict: reproduces",
        "covers:",
        '  - "."',
        "not_covered: []",
        "files:",
        '  "a.csv":',
        "    status: same",
        '    producer: "alice"',
        '    reviewer: "bob"',
        f'    deposited: {{sha256: "{sh}", rows: 3, at: "{e["deposited"]["at"]}"}}',
        f'    reviewed: {{sha256: "{sh}", rows: 3}}',
        '    z: {status: "no Z:", filled_by: null}',
        "not_rerun: []", ""]).encode("utf-8")

    # a rerun with the same result leaves the file as it was
    os.utime(file, (1577836800, 1577836800))
    p.save(DF, "gn/a.csv", isid=KEYS)
    assert file.read_bytes() == before
    assert file.stat().st_mtime < 1609459200


def test_same_rows_and_differs_with_the_counts(p, capsys):
    p.deposit(DF, "gn/a.csv")

    # another order of rows
    p.save(DF.iloc[[2, 0, 1]], "gn/a.csv", isid=KEYS)
    e = p.of("gn")["files"]["a.csv"]
    assert e["status"] == "same rows"
    assert e["reviewed"]["sha256"] != e["deposited"]["sha256"]
    assert e["rows"] == {"added": 0, "removed": 0, "changed": 0}
    assert p.of("gn")["verdict"] == "reproduces"

    # one value changed, one row removed, one added
    new = pd.concat([DF.iloc[:2].assign(OBS_VALUE=[1.5, 9.0]),
                     pd.DataFrame({"REF_AREA": ["DDD"], "TIME_PERIOD": [2020], "OBS_VALUE": [4.5]})])
    capsys.readouterr()
    p.save(new, "gn/a.csv", isid=KEYS)
    assert ("[cso_toolkit.dw_save] review: gn/a.csv DIFFERS from the deposit: 1 rows added, "
            "1 removed, 1 changed (deposited by alice)") in capsys.readouterr().out
    y = p.of("gn")
    assert y["verdict"] == "differs"
    assert y["files"]["a.csv"]["status"] == "differs"
    assert y["files"]["a.csv"]["rows"] == {"added": 1, "removed": 1, "changed": 1}
    assert (y["files"]["a.csv"]["deposited"]["rows"], y["files"]["a.csv"]["reviewed"]["rows"]) == (3, 3)

    # the keys of the deposit's record are used when the call gives none
    p.save(DF.iloc[[1, 2, 0]], "gn/a.csv")
    assert p.of("gn")["files"]["a.csv"]["status"] == "same rows"

    # the same rows with a column more, or a column less: differs, never "same rows"
    capsys.readouterr()
    p.save(DF.iloc[[2, 0, 1]].assign(NOTE=["z", "x", "y"]), "gn/a.csv", isid=KEYS)
    assert ("review: gn/a.csv DIFFERS from the deposit: 0 rows added, 0 removed, 0 changed; "
            "1 columns added, 0 removed (deposited by alice)") in capsys.readouterr().out
    e = p.of("gn")["files"]["a.csv"]
    assert e["status"] == "differs"
    assert e["rows"] == {"added": 0, "removed": 0, "changed": 0}
    assert e["columns"] == {"added": 1, "removed": 0}
    assert p.of("gn")["verdict"] == "differs"
    p.save(DF.iloc[[2, 0, 1]][["REF_AREA", "TIME_PERIOD"]], "gn/a.csv", isid=KEYS)
    e = p.of("gn")["files"]["a.csv"]
    assert e["status"] == "differs"
    assert e["columns"] == {"added": 0, "removed": 1}
    # the entry of another file is read back with its columns, and kept
    p.deposit(DF, "gn/b.csv")
    p.save(DF, "gn/b.csv", isid=KEYS)
    assert p.of("gn")["files"]["a.csv"]["columns"] == {"added": 0, "removed": 1}
    # and the same columns again: no `columns`
    p.save(DF.iloc[[2, 0, 1]], "gn/a.csv", isid=KEYS)
    e = p.of("gn")["files"]["a.csv"]
    assert e["status"] == "same rows"
    assert "columns" not in e

    # too large to compare: differs, and the rows are not counted
    _state.configure(dw_review_compare_max=1)
    capsys.readouterr()
    p.save(DF.iloc[[2, 0, 1]], "gn/a.csv", isid=KEYS)
    assert "DIFFERS from the deposit; the rows were not compared" in capsys.readouterr().out
    e = p.of("gn")["files"]["a.csv"]
    assert e["status"] == "differs"
    assert "rows" not in e


def test_not_deposited_and_deposited_files_that_were_not_rerun(p):
    p.deposit(DF, "gn/a.csv")
    p.deposit(DF, "gn/b.csv")
    p.deposit(DF, "gn/sub/b.csv")
    p.deposit(DF, "other/c.csv")

    # only a.csv is rerun: b.csv is deposited beside it and was not; sub/ is a
    # part of the folder the review does not cover; other/ is another folder
    p.save(DF, "gn/a.csv", isid=KEYS)
    y = p.of("gn")
    assert y["verdict"] == "incomplete"
    assert y["covers"] == ["."]
    assert y["not_rerun"] == ["b.csv"]
    assert y["not_covered"] == ["sub"]
    assert not (p.review / "other" / "review.yml").exists()

    # a new file, never deposited
    p.save(DF, "gn/new.csv", isid=KEYS)
    y = p.of("gn")
    assert list(y["files"]) == ["a.csv", "new.csv"]
    e = y["files"]["new.csv"]
    assert e["status"] == "not deposited"
    assert e["producer"] is None
    assert e["reviewer"] == "bob"
    assert e["deposited"]["sha256"] is None
    assert e["reviewed"]["rows"] == 3

    # the rest rerun: still incomplete, because new.csv has nothing to be compared with
    p.save(DF, "gn/b.csv", isid=KEYS)
    p.save(DF, "gn/sub/b.csv", isid=KEYS)
    y = p.of("gn")
    assert y["not_rerun"] == []
    assert y["covers"] == [".", "sub"]
    assert y["not_covered"] == []
    assert list(y["files"]) == ["a.csv", "b.csv", "new.csv", "sub/b.csv"]
    assert y["verdict"] == "incomplete"

    # once it is deposited, the folder reproduces
    p.deposit(DF, "gn/new.csv")
    p.save(DF, "gn/new.csv", isid=KEYS)
    assert p.of("gn")["verdict"] == "reproduces"

    # a file at the root of the working data has a review file of its own
    p.deposit(DF, "top.csv")
    p.save(DF, "top.csv", isid=KEYS)
    y = p.of("_root")
    assert list(y["files"]) == ["top.csv"]
    assert y["verdict"] == "reproduces"


def test_a_deposited_file_without_a_record_is_hashed_up_to_a_size(p, capsys):
    p.deposit(DF, "gn/a.csv")
    record = p.canon / "gn" / "a.csv.provenance.json"
    record.unlink()
    p.save(DF, "gn/a.csv", isid=KEYS)
    e = p.of("gn")["files"]["a.csv"]
    assert e["status"] == "same"
    assert e["producer"] is None                           # nothing says who deposited it
    assert e["deposited"]["rows"] is None

    # a record that cannot be read is no record
    record.write_text("{ not json", encoding="utf-8")
    p.save(DF, "gn/a.csv", isid=KEYS)
    assert p.of("gn")["files"]["a.csv"]["status"] == "same"
    record.unlink()

    # too large to hash here: not checked, said whatever the verbosity
    _state.configure(dw_review_hash_max=1)
    capsys.readouterr()
    p.save(DF, "gn/a.csv", isid=KEYS)
    assert "[cso_toolkit.dw_save] review: gn/a.csv was NOT CHECKED" in capsys.readouterr().out
    y = p.of("gn")
    assert y["files"]["a.csv"]["status"] == "not checked"
    assert y["verdict"] == "incomplete"


def test_quiet_when_it_reproduces_always_when_it_does_not(p, capsys):
    p.deposit(DF, "gn/a.csv")
    capsys.readouterr()
    p.save(DF, "gn/a.csv", isid=KEYS)
    assert "review:" not in capsys.readouterr().out
    _state.configure(dw_verbose=True)
    p.save(DF, "gn/a.csv", isid=KEYS)
    assert ("review: gn/a.csv is the same as the deposit, byte for byte (deposited by alice)"
            in capsys.readouterr().out)
    p.save(DF, "gn/z.csv", isid=KEYS)
    assert "review: gn/z.csv is not in the deposit" in capsys.readouterr().out


def test_when_there_is_no_check_and_no_review_file(p, capsys):
    # review=False
    p.deposit(DF, "gn/a.csv")
    p.save(DF, "gn/a.csv", isid=KEYS, review=False)
    assert not p.review.exists()

    # the session sets no dw_records_dir: the check is made and said, no file is written
    _state.configure(dw_records_dir=None, dw_verbose=True)
    capsys.readouterr()
    p.save(DF, "gn/a.csv", isid=KEYS)
    assert "review: gn/a.csv is the same as the deposit" in capsys.readouterr().out
    assert not p.review.exists()

    # raw data: checked and said, but the review files are about the working data
    raw, rawc = p.root / "rawsandbox", p.root / "rawdeposit"
    raw.mkdir()
    rawc.mkdir()
    _state.configure(teamsRawData=str(raw), teamsRawDataCanonical=str(rawc), dw_records_dir="review")
    m.dw_save(DF, str(raw / "src" / "r.csv"), isid=KEYS)
    assert "review: src/r.csv is not in the deposit" in capsys.readouterr().out
    assert not p.review.exists()

    # a path outside the sandbox roots has no deposited counterpart
    m.dw_save(DF, str(p.root / "elsewhere" / "e.csv"), isid=KEYS)
    assert "review:" not in capsys.readouterr().out

    # producer mode: the file written is the deposit
    _state.configure(dw_mode="producer", teamsWrkData=str(p.canon), teamsWrkDataCanonical=str(p.canon))
    m.dw_save(DF, str(p.canon / "gn" / "p.csv"), isid=KEYS, allow_canonical_write=True)
    assert "review:" not in capsys.readouterr().out
    assert sorted(f.name for f in p.review.rglob("*") if f.is_file()) == ["produced.yml", "report_producer.md"]


def test_a_wrong_setting_or_a_failing_check_never_undoes_the_save(p, monkeypatch):
    p.deposit(DF, "gn/a.csv")
    for bad in (["a", "b"], "", "  ", 3):
        _state.configure(dw_records_dir=bad)
        shutil.rmtree(p.sandbox / "gn", ignore_errors=True)
        with pytest.warns(UserWarning, match="`dw_records_dir` must be one folder name; no review file was written"):
            p.save(DF, "gn/a.csv", isid=KEYS)
        assert (p.sandbox / "gn" / "a.csv").exists()

    # a relative folder without rootFolder
    _state.configure(dw_records_dir="review", rootFolder=None)
    with pytest.warns(UserWarning, match="`rootFolder` is not set; no review file was written"):
        p.save(DF, "gn/a.csv", isid=KEYS)
    assert not p.review.exists()

    # an absolute folder is used as it is
    abs_ = p.root / "elsewhere" / "reviews"
    _state.configure(dw_records_dir=str(abs_))
    with warnings.catch_warnings():
        warnings.simplefilter("error")
        p.save(DF, "gn/a.csv", isid=KEYS)
    assert (abs_ / "gn" / "review.yml").exists()

    # a review file that cannot be read is rewritten from this check
    (abs_ / "gn" / "review.yml").write_text("files:\n  - not\n  - a map\n", encoding="utf-8")
    p.save(DF, "gn/a.csv", isid=KEYS)
    assert p.of("gn", abs_)["files"]["a.csv"]["status"] == "same"

    # the check itself fails: a warning, and the file is there
    def boom(*args, **kwargs):
        raise RuntimeError("boom")

    monkeypatch.setattr(dw_review, "_check", boom)
    shutil.rmtree(p.sandbox / "gn", ignore_errors=True)
    with pytest.warns(UserWarning, match="The review check of a.csv failed: boom"):
        p.save(DF, "gn/a.csv", isid=KEYS)
    assert (p.sandbox / "gn" / "a.csv").exists()


def test_names_that_need_quoting_are_written_and_read_back(p, monkeypatch):
    p.deposit(DF, "gn/a b #1.csv", user='o"brien\\x')
    monkeypatch.setenv("USERNAME", "d'arc: y")
    p.save(DF, "gn/a b #1.csv", isid=KEYS)
    y = p.of("gn")
    assert list(y["files"]) == ["a b #1.csv"]
    e = y["files"]["a b #1.csv"]
    assert e["producer"] == 'o"brien\\x'
    assert e["reviewer"] == "d'arc: y"
    assert e["status"] == "same"


def test_the_hash_is_this_saves_never_a_record_an_earlier_save_left(p):
    # Review of #575: with provenance=False the record of the save before
    # stays beside the file; it was read as this file's, so other data read
    # as "same".
    p.deposit(DF, "gn/a.csv")
    p.save(DF, "gn/a.csv", isid=KEYS)
    assert p.of("gn")["files"]["a.csv"]["status"] == "same"
    p.save(DF.assign(OBS_VALUE=DF["OBS_VALUE"] + 1), "gn/a.csv", isid=KEYS, provenance=False)
    e = p.of("gn")["files"]["a.csv"]
    assert e["status"] != "same"
    assert e["reviewed"]["sha256"] == sha(p.sandbox / "gn" / "a.csv")


def test_with_dw_autostage_on_the_rows_are_still_compared(p):
    # Review of #575: dw_use() staged the deposit into the sandbox, where the
    # file just written is, and the rows were never compared.
    _state.configure(dw_autostage=True)
    p.deposit(DF, "gn/a.csv")
    p.save(DF.iloc[[2, 0, 1]], "gn/a.csv", isid=KEYS)
    e = p.of("gn")["files"]["a.csv"]
    assert e["status"] == "same rows"
    assert e["rows"] == {"added": 0, "removed": 0, "changed": 0}


def test_a_dta_with_the_same_rows_is_same_rows_as_in_stata(p):
    # Review of #575: a .dta holds the time it was written, so its bytes
    # differ on every save; only its rows can say it reproduces.
    p.deposit(DF, "gn/a.dta")
    p.save(DF.iloc[[2, 0, 1]], "gn/a.dta", isid=KEYS)
    y = p.of("gn")
    assert y["files"]["a.dta"]["status"] == "same rows"
    assert y["verdict"] == "reproduces"


def test_a_records_folder_under_the_home_folder_is_expanded(p, monkeypatch, tmp_path):
    # Review of #575: "~/records" made a folder named "~" in the working
    # directory; R reads it as the user's folder.
    home = tmp_path / "home"
    home.mkdir()
    monkeypatch.setenv("HOME", str(home))
    monkeypatch.setenv("USERPROFILE", str(home))
    monkeypatch.chdir(tmp_path)
    _state.configure(dw_records_dir="~/records")
    p.deposit(DF, "gn/a.csv")
    p.save(DF, "gn/a.csv", isid=KEYS)
    assert (home / "records" / "gn" / "review.yml").is_file()
    assert not (tmp_path / "~").exists()


def test_not_checked_says_why(p, capsys, monkeypatch):
    p.deposit(DF, "gn/a.csv")
    p.deposit(DF, "gn/later.csv")

    # the deposit's library is not synced on this machine: not checked, said
    # whatever the verbosity, never "not deposited"
    _state.configure(teamsWrkDataCanonical=str(p.root / "not-synced"))
    capsys.readouterr()
    p.save(DF, "gn/a.csv", isid=KEYS)
    out = capsys.readouterr().out
    assert "review: gn/a.csv was NOT CHECKED: the deposit's folder " in out
    assert " is not on this machine (is that library synced?)" in out
    y = p.of("gn")
    assert y["files"]["a.csv"]["status"] == "not checked"
    assert y["files"]["a.csv"]["deposited"]["sha256"] is None
    assert y["verdict"] == "incomplete"
    assert y["not_rerun"] == []                            # no deposit here to list
    _state.configure(teamsWrkDataCanonical=str(p.canon))

    # a record that holds no SHA-256, and no file to hash
    (p.canon / "gn" / "b.csv.provenance.json").write_text('{"user": "alice"}', encoding="utf-8")
    p.save(DF, "gn/b.csv", isid=KEYS)
    assert ("review: gn/b.csv was NOT CHECKED: the deposit's provenance record of it holds no SHA-256, "
            "and the file is not there to hash") in capsys.readouterr().out
    assert p.of("gn")["files"]["b.csv"]["producer"] == "alice"

    # no record, and the deposited file cannot be read to hash it
    (p.canon / "gn" / "a.csv.provenance.json").unlink()
    real = dw_review._sha256_file

    def locked(f):
        if "/deposit/" in str(f).replace("\\", "/").lower():
            raise OSError("the file is locked")
        return real(f)

    monkeypatch.setattr(dw_review, "_sha256_file", locked)
    p.save(DF, "gn/a.csv", isid=KEYS)
    assert ("review: gn/a.csv was NOT CHECKED: the deposit has no provenance record of it, and the file "
            "could not be read to hash it") in capsys.readouterr().out
    assert p.of("gn")["files"]["a.csv"]["status"] == "not checked"

    # too large to hash: the reason is said
    _state.configure(dw_review_hash_max=1)
    p.save(DF, "gn/a.csv", isid=KEYS)
    assert "the file is too large to hash" in capsys.readouterr().out


def test_a_review_file_that_cannot_be_written_warns_and_the_save_stands(p):
    p.deposit(DF, "gn/a.csv")
    # a folder where the review file goes: it cannot be opened for writing
    (p.review / "gn" / "review.yml").mkdir(parents=True)
    with pytest.warns(UserWarning, match="The review check of a.csv failed"):
        p.save(DF, "gn/a.csv", isid=KEYS)
    assert (p.sandbox / "gn" / "a.csv").exists()
    assert (p.review / "gn" / "review.yml").is_dir()


def test_a_review_of_one_vintage_covers_it_and_can_reproduce(p):
    """#580: the deposit's other vintages are listed as not covered."""
    for v in ("2025Q1", "2025Q2"):
        for f in ("a.csv", "b.csv"):
            p.deposit(DF, f"gn/{v}/{f}")

    # 2025Q2 rerun in part: its b.csv was not rerun; 2025Q1 is not covered
    p.save(DF, "gn/2025Q2/a.csv", isid=KEYS)
    y = p.of("gn")
    assert y["verdict"] == "incomplete"
    assert y["covers"] == ["2025Q2"]
    assert y["not_rerun"] == ["2025Q2/b.csv"]
    assert y["not_covered"] == ["2025Q1"]

    # 2025Q2 rerun in full: it reproduces, and the file says 2025Q1 was not reviewed
    p.save(DF, "gn/2025Q2/b.csv", isid=KEYS)
    y = p.of("gn")
    assert y["verdict"] == "reproduces"
    assert y["not_rerun"] == []
    assert y["not_covered"] == ["2025Q1"]

    # one file of 2025Q1 rerun: that vintage is covered now, and its other file was not rerun
    p.save(DF, "gn/2025Q1/a.csv", isid=KEYS)
    y = p.of("gn")
    assert y["verdict"] == "incomplete"
    assert y["covers"] == ["2025Q1", "2025Q2"]
    assert y["not_rerun"] == ["2025Q1/b.csv"]
    assert y["not_covered"] == []

    # a file directly in the folder is in a part of its own, "."
    p.deposit(DF, "gn/top.csv")
    p.save(DF, "gn/2025Q1/b.csv", isid=KEYS)
    y = p.of("gn")
    assert y["verdict"] == "reproduces"
    assert y["not_covered"] == ["."]
    p.save(DF, "gn/top.csv", isid=KEYS)
    y = p.of("gn")
    assert y["covers"] == [".", "2025Q1", "2025Q2"]
    assert y["not_covered"] == []
    assert y["verdict"] == "reproduces"


def test_an_entry_whose_file_left_the_sandbox_is_dropped_and_said(p, capsys):
    """#580: its deposited file is listed again, as not rerun or not covered."""
    p.deposit(DF, "gn/a.csv")
    p.deposit(DF, "gn/old.csv")
    p.deposit(DF, "gn/2025Q1/c.csv")
    p.save(DF, "gn/a.csv", isid=KEYS)
    p.save(DF.iloc[:2], "gn/old.csv", isid=KEYS)
    p.save(DF, "gn/2025Q1/c.csv", isid=KEYS)
    assert p.of("gn")["verdict"] == "differs"

    # an output renamed: old.csv and 2025Q1/c.csv leave the sandbox, new.csv is written
    for f in ("old.csv", "2025Q1/c.csv"):
        (p.sandbox / "gn" / f).unlink()
    _state.configure(dw_verbose=True)
    capsys.readouterr()
    p.save(DF, "gn/new.csv", isid=KEYS)
    out = capsys.readouterr().out
    assert ("review: gn/2025Q1/c.csv is no longer in the sandbox, so its entry in the review file "
            "is dropped") in out
    assert "review: gn/old.csv is no longer in the sandbox, so its entry in the review file is dropped" in out
    y = p.of("gn")
    assert list(y["files"]) == ["a.csv", "new.csv"]
    # the old `differs` no longer pins the verdict, and nothing is hidden: the
    # deposited old.csv was not rerun, and 2025Q1 is not covered
    assert y["not_rerun"] == ["old.csv"]
    assert y["not_covered"] == ["2025Q1"]
    assert y["verdict"] == "incomplete"

    # said like the rest of dw_save(): quiet by default
    p.save(DF, "gn/old.csv", isid=KEYS)
    (p.sandbox / "gn" / "old.csv").unlink()
    _state.configure(dw_verbose=False)
    capsys.readouterr()
    p.save(DF, "gn/a.csv", isid=KEYS)
    assert capsys.readouterr().out == ""
    assert list(p.of("gn")["files"]) == ["a.csv", "new.csv"]
