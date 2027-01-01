"""Tests for tools/release_report.py: a release holds the report of its own records.

    python -m pytest tools
"""
from __future__ import annotations

import importlib.util
import json
import subprocess
from pathlib import Path

import pytest

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("release_report", HERE / "release_report.py")
rr = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rr)


@pytest.fixture
def repo(tmp_path):
    """A repository with a QA run, a certificate and their report, all committed."""
    def git(*a):
        return subprocess.run(["git", "-C", str(tmp_path), "-c", "user.name=t", "-c", "user.email=t@example.org",
                               "-c", "core.autocrlf=false", *a], check=True, capture_output=True, text=True,
                              encoding="utf-8").stdout.strip()

    def put(rel, text):
        (tmp_path / rel).parent.mkdir(parents=True, exist_ok=True)
        (tmp_path / rel).write_text(text, encoding="utf-8", newline="\n")

    def commit():
        git("add", "-A")
        git("commit", "-q", "--allow-empty", "-m", "x")
        return git("rev-parse", "HEAD")

    def qa_run(result="GATE GREEN"):
        sha = commit()
        old = (tmp_path / rr.qa.HISTORY).read_text(encoding="utf-8") if (tmp_path / rr.qa.HISTORY).exists() else ""
        put(rr.qa.HISTORY, old + f"====\nTest Run:  1 Jan 2027\nStarted:   10:00:00\nEnded:     10:01:00\n"
            f"Commit:    {sha}\nDirty:     no\nVersion:   1.0.0\nSuites:    1 run, 1 green, 0 red\nChecks:    3 of 3\n"
            f"  - a                          passed      3 checks    4 asserts     7s\nResult:    {result}\n====\n")
        commit()

    def certificate(result="pass"):
        h, _ = rr.certify.content_hash(tmp_path)
        ok = {"status": "pass", "note": ""}
        cert = {"content_hash": h, "commit": git("rev-parse", "HEAD"), "created_at": "2027-01-01T09:30:00Z",
                "result": result, "stata_suites": {"test_a": ok},
                "versions": {"r": {"version": "R version 4.6.1 (2026-06-01)"}, "python": {"version": "3.14.6"},
                             "stata": {"version": "17"}},
                "cases": {"one": {"title": "a | b", "results": {
                    "r": ok, "python": ok, "stata": {"status": "gap", "note": "#1: not there"}}}}}
        put(f".parity/{h}.json", json.dumps(cert))
        commit()

    def write():
        put(rr.PAGE, rr.render(rr.records(tmp_path, "HEAD")))
        commit()

    git("init", "-q")
    for p in rr.certify.CERT_PATHS:
        put(p if "." in p.rsplit("/", 1)[-1] else f"{p}/x.txt", "one")
    put("stata/tests/test_a.do", "* DET-01. asks")
    put(rr.qa.PKG, "d Version: 1.0.0\n")
    return type("R", (), {"path": tmp_path, "put": staticmethod(put), "commit": staticmethod(commit),
                          "git": staticmethod(git), "qa_run": staticmethod(qa_run),
                          "certificate": staticmethod(certificate), "write": staticmethod(write)})


def ready(repo):
    repo.qa_run()
    repo.certificate()
    repo.write()


def test_a_release_needs_both_records_and_their_report(repo):
    repo.commit()
    assert "Stata QA" in rr.verify(repo.path)[0]
    repo.qa_run()
    assert "no valid parity certificate" in rr.verify(repo.path)[0]
    repo.certificate()
    assert "is missing" in rr.verify(repo.path)[0]
    repo.write()
    assert rr.verify(repo.path) == []


def test_a_report_of_an_earlier_run_is_stale(repo):
    ready(repo)
    repo.qa_run()
    assert "is not the report" in rr.verify(repo.path)[0]
    repo.write()
    assert rr.verify(repo.path) == []


def test_a_report_cannot_be_edited_by_hand(repo):
    ready(repo)
    repo.put(rr.PAGE, (repo.path / rr.PAGE).read_text(encoding="utf-8").replace("| gap |", "| pass |"))
    repo.commit()
    assert "is not the report" in rr.verify(repo.path)[0]


@pytest.mark.parametrize("break_it", [lambda r: r.qa_run("GATE RED"), lambda r: r.certificate("fail")])
def test_there_is_no_report_of_a_failure(repo, break_it):
    ready(repo)
    break_it(repo)
    with pytest.raises(rr.NoReport):
        rr.records(repo.path, "HEAD")


def test_what_the_report_says(repo):
    ready(repo)
    rec = rr.records(repo.path, "HEAD")
    page, plain = rr.render(rec), rr.render(rec, page=False)
    for text in (page, plain):
        assert "**cso-toolkit 1.0.0: every test passed.**" in text
        assert "| Language version | 4.6.1 | 3.14.6 | 17 |" in text
        assert "| Cases that pass | 1 | 1 | 0 |" in text and "| Known gaps | 0 | 0 | 1 |" in text
        assert "| `one` | Stata | gap | #1: not there |" in text
        assert "| `one` | a \\| b | pass | pass | gap |" in text
        assert "| `a` | pass | passed | 3 | 7 |" in text
    assert "{#sec-test-report}" in page and "{#" not in plain
    assert plain.startswith("# Test report: cso-toolkit v1.0.0\n")


def test_the_status_names_are_the_certificate_s():
    page = dict(status="divergence", note="#2: differs")
    ok = {"status": "pass", "note": ""}
    cert = {"cases": {"one": {"title": "t", "results": {"r": ok, "python": page, "stata": ok}}}, "stata_suites": {},
            "versions": {lg: {"version": "1"} for lg in rr.LANGS}, "created_at": "2027-01-01T00:00:00Z",
            "commit": "c" * 40, "content_hash": "h" * 64}
    run = {"Result": "GATE GREEN", "Test Run": "d", "Started": "a", "Ended": "b", "Commit": "c" * 40, "Checks": "0 of 0",
           "suites": []}
    assert "divergence" in rr.certify.LABEL and "gap" in rr.certify.LABEL
    text = rr.render({"cert": cert, "run": run, "version": "1.0.0", "after": False})
    assert "| Known differences | 0 | 1 | 0 |" in text


def test_the_report_says_when_the_code_is_later_than_the_release(repo):
    ready(repo)
    repo.git("tag", "v1.0.0")
    assert not rr.records(repo.path, "HEAD")["after"]
    repo.put("stata/src/x.txt", "two")
    ready(repo)
    assert "have changed since v1.0.0 was released" in rr.render(rr.records(repo.path, "HEAD"))


def test_the_page_is_in_the_handbook():
    assert "    - " + rr.PAGE[len("book/"):] in (rr.REPO / "book" / "_quarto.yml").read_text(encoding="utf-8")
