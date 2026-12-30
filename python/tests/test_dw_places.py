"""dw_sync_places() and dw_commit_manifests() (v0.23.0), and what a reviewer and
a publisher make of the manifests. The R tests are the same (test-dw_places.R);
the parity cases places_sync, places_commit and places_publish have the common
ground.
"""

import json
import os
import shutil

import pandas as pd
import pytest

import cso_toolkit as m
from cso_test_helpers import fetch_clone, git
from cso_toolkit import _state
from cso_toolkit.dw_places import _base_key, _manifest_state
from cso_toolkit.dw_project import _sha256_file

pytestmark = [pytest.mark.skipif(shutil.which("git") is None, reason="git not on PATH"),
              pytest.mark.filterwarnings("ignore")]
EXT = ".provenance.json"


def _clone(tmp_path, **kw):
    d = fetch_clone(tmp_path, **kw)
    a = d / "a"
    for k, v in (("user.name", "test"), ("user.email", "test@example.org"), ("commit.gpgsign", "false")):
        git(a, "config", k, v)
    git(a, "add", "-A")
    git(a, "commit", "-q", "-m", "start")
    (d / "z/wrk").mkdir(parents=True, exist_ok=True)
    return d


@pytest.fixture
def d(tmp_path):
    return _clone(tmp_path)


def _put(f, v=1):
    f.parent.mkdir(parents=True, exist_ok=True)
    f.write_bytes(f"id,v\n1,{v}\n".encode())


def _val(f):
    return f.read_text().splitlines()[1].split(",")[1]


def _rec(f):
    return json.loads(f.with_name(f.name + EXT).read_text(encoding="utf-8"))


def _codes():
    return set(m.dw_warnings(clear=True)["code"])


def _save(v, f, **kw):
    m.dw_save(pd.DataFrame({"id": [1], "v": [v]}), str(f), force=True, **kw)


def _sync(path, **kw):
    x = m.dw_sync_places(path, verbose=False, **kw)
    assert len(x) == 1
    return tuple(x.loc[0, ["status", "record", "made"]])


def test_a_file_saved_without_z_gets_its_copy_and_its_records_later_once(d):
    f = d / "teams/wrk/ed/t.csv"
    _state.configure(dwZDrive=str(d / "gone"), dw_z_available=False)
    _save(1, f)
    _state.configure(dwZDrive=str(d / "z"), dw_z_available=True)
    assert _sync(f.parent, dry_run=True)[2] == "z" and not (d / "z/wrk/ed/t.csv").exists()
    assert _sync(f.parent) == ("copied", "updated", "z")
    recs = [_rec(d / p / "ed/t.csv") for p in ("a/01/wrk", "teams/wrk", "z/wrk")]
    assert recs[0] == recs[1] == recs[2]
    assert recs[0]["places"] == {"repo": "original", "teams": "copy", "z": "copy"}
    assert _sync(d / "a/01/wrk/ed") == ("same", "same", "")


def test_a_difference_is_listed_unless_one_file_and_its_place_are_named(d):
    f, z = d / "teams/wrk/ed/t.csv", d / "z/wrk/ed/t.csv"
    _save(1, f)
    _put(z, 9)
    _codes()
    assert _sync(f.parent)[0] == "differs"
    assert _codes() == {"PLACES_DIFFER"} and _val(z) == "9"
    assert _sync(f, by_hand="teams") == ("replaced", "same", "z")
    assert _val(z) == _val(f)
    assert len(list((z.parent / "_superseded").glob("*.csv"))) == 1


def test_a_file_placed_by_hand_on_teams_gets_a_record_that_says_so(d):
    f = d / "teams/raw/ed/targets.csv"
    _put(f)
    assert _sync(f.parent) == ("copied", "none", "repo z")
    assert "PLACES_NO_RECORD" in _codes()
    assert _sync(f.parent, by_hand="teams") == ("same", "by hand", "")
    r = _rec(d / "a/01/raw/ed/targets.csv")
    assert (r["record_origin"], r["metadata"]["placed_in"], r["path"]) == ("by hand", "teams", "raw/ed/targets.csv")
    assert r["sha256"] == _sha256_file(str(f)) and r["metadata"]["bytes"] == f.stat().st_size
    _put(f, 2)
    assert _sync(f, by_hand="teams")[0] == "replaced"
    assert _rec(d / "z/raw/ed/targets.csv")["sha256"] == _sha256_file(str(f))


def test_a_file_here_does_not_replace_a_deposits_file_nobody_read(d):
    theirs, mine = d / "teams/raw/ed/t.csv", d / "a/01/raw/ed/t.csv"
    _put(theirs, 1)
    _put(mine, 2)
    with pytest.raises(PermissionError, match="takeover"):
        _sync(mine, by_hand="repo")
    assert _val(theirs) == "1"
    _sync(mine, by_hand="repo", takeover=True)
    assert _val(theirs) == "2" and _rec(mine)["takeover"]["overrode"] == ["never_read"]


def test_a_file_deleted_from_the_deposit_comes_back_only_by_its_name(d):
    f = d / "teams/wrk/ed/t.csv"
    _save(1, f)
    f.unlink()
    f.with_name(f.name + EXT).unlink()
    assert _sync(f.parent)[0] == "deleted" and not f.exists()
    assert _sync(f)[0] == "copied"
    assert f.exists() and f.with_name(f.name + EXT).exists()


def test_a_file_changed_after_its_record_is_left_alone(d):
    f = d / "teams/raw/ed/t.csv"
    _put(f)
    _sync(f, by_hand="teams")
    for p in ("a/01/raw", "teams/raw", "z/raw"):
        _put(d / p / "ed/t.csv", 7)
    _codes()
    assert _sync(f.parent) == ("changed", "not checked", "")
    assert _codes() == {"PLACES_DIFFER"}


def test_a_folder_kept_on_teams_keeps_its_data_out_of_the_repository(d):
    with open(d / "a/cso_project.yml", "a", encoding="utf-8") as y:
        y.write("  wrk/big: teams\n")
    f = d / "teams/wrk/big/t.csv"
    _put(f)
    assert _sync(f.parent, by_hand="teams")[2] == "z"
    assert not (d / "a/01/wrk/big/t.csv").exists()
    assert _rec(d / "a/01/wrk/big/t.csv")["places"] == {"repo": "manifest only", "teams": "original", "z": "copy"}


def test_only_a_producer_and_only_where_places_is_set(d, tmp_path_factory):
    _state.configure(dw_mode="reviewer")
    for call in (lambda: m.dw_sync_places(d / "teams/wrk"), m.dw_commit_manifests):
        with pytest.raises(PermissionError, match="Only a producer"):
            call()
    _state.configure(dw_mode="producer")
    with pytest.raises(ValueError, match="not in the raw or the working data"):
        m.dw_sync_places(d)
    with pytest.raises(FileNotFoundError):
        m.dw_sync_places(d / "teams/wrk/nowhere")
    with pytest.raises(ValueError, match="by_hand"):
        m.dw_sync_places(d / "teams/wrk", by_hand="home")
    _clone(tmp_path_factory.mktemp("plain"), places=False)
    with pytest.raises(ValueError, match="does not set `places`"):
        m.dw_commit_manifests()


def test_a_commit_has_the_manifests_and_nothing_else(d):
    a = d / "a"
    _save(1, d / "teams/wrk/ed/t.csv")
    _put(d / "teams/raw/ed/\u00e9t\u00e9 1.csv")
    _sync(d / "teams/raw/ed", by_hand="teams")
    (a / "notes.txt").write_text("x")
    git(a, "add", "notes.txt")
    plan = m.dw_commit_manifests(dry_run=True, verbose=False)
    assert len(plan["files"]) == 2 and plan["commit"] is None
    x = m.dw_commit_manifests(verbose=False)
    assert x["files"] == plan["files"]
    assert git(a, "log", "-1", "--format=%H").strip() == x["commit"]
    assert git(a, "log", "-1", "--format=%s").strip() == "Provenance manifests: 2 file(s) in raw/ed, wrk/ed"
    assert len(git(a, "show", "--format=", "--name-only", "HEAD").split("\n")) in (2, 3)
    assert git(a, "diff", "--cached", "--name-only").strip() == "notes.txt"
    assert m.dw_commit_manifests(verbose=False)["files"] == []


def test_a_commit_that_fails_leaves_the_index_as_it_was(d):
    a = d / "a"
    _save(1, d / "teams/wrk/ed/t.csv")
    hook = a / ".git/hooks/pre-commit"
    hook.parent.mkdir(exist_ok=True)
    hook.write_bytes(b"#!/bin/sh\necho not today\nexit 1\n")
    hook.chmod(0o755)
    with pytest.raises(RuntimeError, match="not today"):
        m.dw_commit_manifests(verbose=False)
    assert git(a, "diff", "--cached", "--name-only").strip() == ""
    hook.unlink()
    git(a, "checkout", "-q", "--detach")
    with pytest.raises(RuntimeError, match="not on a branch"):
        m.dw_commit_manifests(verbose=False)


def test_a_manifest_left_out_by_gitignore_or_not_finished_is_not_committed(d):
    a = d / "a"
    for f in ("t", "u"):
        _save(1, d / f"teams/wrk/ed/{f}.csv")
    r = a / "01/wrk/ed/u.csv.provenance.json"
    r.write_text(r.read_text(encoding="utf-8").replace('"teams": "copy"', '"teams": "pending"'), encoding="utf-8")
    _codes()
    x = m.dw_commit_manifests(verbose=False)
    assert x["files"] == ["01/wrk/ed/t.csv.provenance.json"] and x["left_out"] == ["01/wrk/ed/u.csv.provenance.json"]
    assert _codes() == {"MANIFEST_NOT_FINISHED"}
    with open(a / ".gitignore", "a", encoding="utf-8") as g:
        g.write("01/wrk/**/*.provenance.json\n")
    assert m.dw_commit_manifests(verbose=False)["files"] == []


def test_the_manifests_state_is_what_a_publisher_and_a_reviewer_need(d):
    a, f = d / "a", d / "teams/wrk/ed/t.csv"
    _save(1, f)
    assert _manifest_state(str(f))["status"] == "not committed"
    m.dw_commit_manifests(verbose=False)
    s = _manifest_state(str(f))
    assert s["status"] == "same" and len(s["commit"]) == 40
    mine = a / "01/wrk/ed/t.csv.provenance.json"
    rec = json.loads(mine.read_text(encoding="utf-8"))
    mine.write_text(json.dumps({**rec, "sha256": "0" * 64}), encoding="utf-8")
    assert _manifest_state(str(f))["status"] == "differs"
    _state.configure(dw_mode="reviewer")
    _codes()
    m.dw_use(str(f))
    assert "REVIEW_MANIFEST_DIFFERS" in _codes()
    mine.unlink()
    assert _manifest_state(str(f))["status"] == "missing"
    with open(a / ".gitignore", "a", encoding="utf-8") as g:
        g.write("01/wrk/**/*.provenance.json\n")
    git(a, "rm", "-q", "--cached", "01/wrk/ed/t.csv.provenance.json")
    assert _manifest_state(str(f))["status"] == "kept out of Git"


def test_what_a_file_placed_by_hand_settles_and_what_it_does_not(d):
    f = d / "teams/raw/ed/t.csv"
    _put(f)
    r = f.with_name(f.name + EXT)
    r.write_text('{"user": "somebody"}')
    # A record without a checksum may be of another file.
    assert _sync(f.parent)[1] == "updated"
    _sync(f, by_hand="teams")
    assert _rec(f)["record_origin"] == "by hand"
    f.unlink()
    r.unlink()
    assert _sync(f.parent, by_hand="repo")[0] == "deleted" and not f.exists()


def test_a_file_that_cannot_be_read_is_one_failed_file_and_the_folder_goes_on(d, monkeypatch):
    for x in ("a", "b"):
        _put(d / f"teams/raw/ed/{x}.csv")
    read = _base_key

    def key(path, *a, **kw):
        if str(path).endswith("/a.csv"):
            raise OSError(f"[cso_toolkit.places] {path} cannot be read.")
        return read(path, *a, **kw)
    monkeypatch.setattr("cso_toolkit.dw_places._base_key", key)
    with pytest.raises(OSError, match="cannot be read"):
        m.dw_sync_places(d / "teams/raw/ed", by_hand="teams", verbose=False)
    assert (d / "z/raw/ed/b.csv").exists() and "SAVE_COPY_FAILED" in _codes()


@pytest.mark.skipif(os.name != "nt", reason="folder names have one letter case only on Windows")
def test_the_letter_case_of_a_path_or_of_the_project_file_changes_no_record(d):
    _save(1, d / "teams/wrk/ed/t.csv")
    x = m.dw_sync_places(d / "teams/wrk/ED", verbose=False)
    assert tuple(x.loc[0, ["file", "record"]]) == ("wrk/ed/t.csv", "same")
    yml = d / "a/cso_project.yml"
    yml.write_text(yml.read_text().replace("repo_wrk: 01/wrk", "repo_wrk: 01/WRK"))
    m.dw_commit_manifests(verbose=False)
    assert git(d / "a", "log", "-1", "--format=%s").strip().endswith("in wrk/ed")


def test_a_first_commit_is_asked_for_and_git_that_does_not_answer_is_not_a_missing_manifest(d):
    a = d / "a"
    _save(1, d / "teams/wrk/ed/t.csv")
    git(a, "checkout", "-q", "--orphan", "new")
    with pytest.raises(RuntimeError, match="no commit yet"):
        m.dw_commit_manifests(verbose=False)
    (a / ".git").rename(a / ".git_away")
    (a / ".git").write_text("gitdir: nowhere\n")
    assert _manifest_state(str(d / "teams/wrk/ed/t.csv"))["status"] == "not known"
