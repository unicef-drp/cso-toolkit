"""Tests for tools/stata_qa.py: the names of the Stata checks, and the QA run a release needs.

    python -m pytest tools
"""
from __future__ import annotations

import importlib.util
import subprocess
from pathlib import Path

import pytest

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("stata_qa", HERE / "stata_qa.py")
qa = importlib.util.module_from_spec(spec)
spec.loader.exec_module(qa)

FAMS = ["DET", "ERR"]


def names(*ids, retired=()):
    return qa.check_names("".join(f"* {i}. asks something\nassert 1\n" for i in ids), FAMS, set(retired))


def test_the_suites_in_this_tree_have_valid_names():
    assert qa.lint() == []


@pytest.mark.parametrize("ids, retired, wrong", [
    (["DET-01", "ERR-01", "DET-02", "DET-02a", "DET-02b", "DET-03"], [], None),
    (["DET-01", "DET-03"], ["DET-02"], None),
    (["DET-01", "DET-03"], [], "out of order"),
    (["DET-02"], [], "after the start"),
    (["DET-01", "DET-02", "DET-01a"], [], "out of order"),
    (["DET-01", "DET-01"], [], "used twice"),
    (["DET-01", "KEPT-01"], [], "KEPT is not a family"),
    (["DET-01", "DET-02"], ["DET-02"], "retired"),
    ([], [], "no check has a name"),
])
def test_names(ids, retired, wrong):
    errs = names(*ids, retired=retired)
    assert errs == [] if wrong is None else any(wrong in e for e in errs)


def test_a_name_inside_mata_is_not_a_check():
    assert qa.check_names("mata:\n* DET-09. text\nend\n* DET-01. asks\n", FAMS, set()) == []


@pytest.fixture
def repo(tmp_path):
    """A repository with one suite; `run(...)` records a QA run of the current commit."""
    def git(*a):
        return subprocess.run(["git", "-C", str(tmp_path), "-c", "user.name=t", "-c", "user.email=t@example.org",
                               "-c", "core.autocrlf=false", *a], check=True, capture_output=True, text=True).stdout.strip()

    def put(rel, text):
        (tmp_path / rel).parent.mkdir(parents=True, exist_ok=True)
        (tmp_path / rel).write_text(text, encoding="utf-8")

    def commit():
        git("add", "-A")
        git("commit", "-q", "--allow-empty", "-m", "x")
        return git("rev-parse", "HEAD")

    def run(result="GATE GREEN", dirty="no", version="1.0.0", suites="1 run, 1 green, 0 red", sha=None):
        old = (tmp_path / qa.HISTORY).read_text(encoding="utf-8") if (tmp_path / qa.HISTORY).exists() else ""
        put(qa.HISTORY, old + f"====\nTest Run:  30 Dec 2026\nCommit:    {sha or git('rev-parse', 'HEAD')}\n"
            f"Dirty:     {dirty}\nVersion:   {version}\nSuites:    {suites}\nResult:    {result}\n====\n")
        commit()

    git("init", "-q")
    put("stata/src/a.ado", "one")
    put("stata/tests/test_a.do", "* DET-01. asks")
    for p in qa.INSTALL:
        put(p, "one")
    put(qa.PKG, "d Version: 1.0.0\n")
    commit()
    return type("R", (), {"path": tmp_path, "put": staticmethod(put), "commit": staticmethod(commit),
                          "run": staticmethod(run)})


def test_a_release_needs_a_run(repo):
    assert "no run is recorded" in qa.verify(repo.path)[0]
    repo.run()
    assert qa.verify(repo.path) == []


def test_other_files_may_change_after_the_run_and_stata_code_may_not(repo):
    repo.run()
    repo.put("README.md", "text")
    repo.commit()
    assert qa.verify(repo.path) == []
    repo.put("stata/src/a.ado", "two")
    repo.commit()
    assert "no full run of this Stata code" in qa.verify(repo.path)[0]


@pytest.mark.parametrize("bad, says", [
    ({"result": "GATE RED"}, "GATE RED"),
    ({"dirty": "yes"}, "uncommitted"),
    ({"version": "0.9.0"}, "version 0.9.0"),
    ({"suites": "0 run, 0 green, 0 red"}, "1 suites"),
])
def test_the_last_run_of_the_code_decides(repo, bad, says):
    repo.run()
    repo.run(**bad)
    assert any(says in e for e in qa.verify(repo.path))
    repo.run()
    assert qa.verify(repo.path) == []


def test_a_run_of_an_unknown_commit_does_not_count(repo):
    repo.run(sha="0" * 40)
    assert "no full run" in qa.verify(repo.path)[0]


def test_changed_code_needs_a_higher_version(repo):
    old = repo.commit()
    assert qa.newer(repo.path, "HEAD", old) == []                      # nothing changed
    repo.put("README.md", "text")
    repo.put("stata/tests/test_a.do", "* DET-01. asks more")
    repo.commit()
    assert qa.newer(repo.path, "HEAD", old) == []                      # only text and tests
    repo.put("stata/src/a.ado", "two")
    repo.commit()
    repo.run()
    assert qa.verify(repo.path) == []                                  # green, and still 1.0.0
    assert "it must be higher" in qa.newer(repo.path, "HEAD", old)[0]
    for version, ok in [("0.9.9", False), ("1.0.0-rc1", False), ("1.0.0.1", True), ("1.0.10", True), ("1.10.0", True)]:
        repo.put(qa.PKG, f"d Version: {version}\n")
        repo.commit()
        assert (qa.newer(repo.path, "HEAD", old) == []) is ok, version


@pytest.mark.parametrize("path", [p for p in qa.INSTALL if p != qa.PKG])
def test_a_changed_install_file_needs_a_new_run(repo, path):
    repo.run()
    repo.put(path, "two")
    repo.commit()
    assert "no full run of this Stata code" in qa.verify(repo.path)[0]


def test_the_record_covers_every_file_net_install_reads():
    st = qa.REPO / "stata"
    files = {f"stata/{p.name}" for p in [*st.glob("*.pkg"), *st.glob("*.toc"), *st.glob("*.do")]}
    assert files == set(qa.INSTALL) <= set(qa.CODE)


def test_a_base_that_is_no_commit_is_an_error(repo):
    assert "not a commit" in qa.newer(repo.path, "HEAD", "0" * 40)[0]
