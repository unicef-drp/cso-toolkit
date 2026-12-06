"""Tests for stata/src/dw_stata_helpers.py (no Stata needed).

    python -m pytest stata/tests
The Stata side is covered by stata/tests/test_collab_guards.do.
"""
from __future__ import annotations

import hashlib
import importlib.util
import json
import re
import shutil
import subprocess
from pathlib import Path

import pytest

SRC = Path(__file__).resolve().parents[1] / "src" / "dw_stata_helpers.py"
spec = importlib.util.spec_from_file_location("dw_stata_helpers", SRC)
h = importlib.util.module_from_spec(spec)
spec.loader.exec_module(h)


def write(path: Path, data: bytes, user: str, at: str, **extra) -> None:
    path.write_bytes(data)
    side = {"sha256": hashlib.sha256(data).hexdigest(), "user": user, "written_at": at, **extra}
    Path(str(path) + ".provenance.json").write_text(json.dumps(side), encoding="utf-8")


def test_sha256_and_timestamps(tmp_path):
    p = tmp_path / "x.dta"
    p.write_bytes(b"abc")
    assert h.sha256_file(str(p)) == hashlib.sha256(b"abc").hexdigest()
    assert re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\+0000", h.utc_now())
    assert h.parse_iso("2026-11-20T10:00:00+0000") < h.parse_iso("2026-11-21T10:00:00+0000")
    assert h.parse_iso("21 Nov 2026 10:00:00") is None        # Stata's old local format


def test_sha256_file_matches_the_other_languages(tmp_path):
    # Mirror of R's test-dw_sha256_file.R and Python's test_sha256_file.py:
    # the hash dw_save records from Stata, which has no SHA-256 of its own.
    files = {
        "all_bytes.bin": bytes(range(256)),
        "crlf.csv": b"iso3,value\r\nAFG,1\r\nBGD,2\r\n",
        "lf.csv": b"iso3,value\nAFG,1\nBGD,2\n",
        "empty.csv": b"",
        "blocks.bin": bytes(i % 251 for i in range((1 << 20) + 7)),  # over one 1 MiB read
    }
    for name, data in files.items():
        (tmp_path / name).write_bytes(data)
        assert h.sha256_file(str(tmp_path / name)) == hashlib.sha256(data).hexdigest(), name
    assert h.sha256_file(str(tmp_path / "empty.csv")) == (
        "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    assert h.sha256_file(str(tmp_path / "lf.csv")) != h.sha256_file(str(tmp_path / "crlf.csv"))
    with pytest.raises(FileNotFoundError):
        h.sha256_file(str(tmp_path / "absent.csv"))
    with pytest.raises(OSError):      # IsADirectoryError, or PermissionError on Windows
        h.sha256_file(str(tmp_path))


def test_no_sidecar_or_no_file_fires_nothing(tmp_path):
    p = tmp_path / "x.dta"
    r = h.preflight(str(p), "jp", "2000-01-01T00:00:00+0000", False)
    assert r["fired"] == [] and r["previous_sha256"] == ""
    p.write_bytes(b"abc")
    assert h.preflight(str(p), "jp", "2000-01-01T00:00:00+0000", False)["fired"] == []


def test_out_of_band(tmp_path):
    p = tmp_path / "x.dta"
    write(p, b"abc", "jp", "2026-11-20T10:00:00+0000")
    p.write_bytes(b"abcd")                                         # changed without dw_save
    r = h.preflight(str(p), "jp", "2999-01-01T00:00:00+0000", False)
    assert r["fired"] == ["out_of_band"] and "out-of-band" in r["why"][0]
    assert r["previous_sha256"] == hashlib.sha256(b"abcd").hexdigest()
    assert h.preflight(str(p), "jp", "2999-01-01T00:00:00+0000", True)["fired"] == []   # reviewer


def test_concurrent_note_and_baseline(tmp_path):
    p = tmp_path / "x.dta"
    write(p, b"abc", "karen", "2026-11-20T10:00:00+0000")
    assert h.preflight(str(p), "jp", "2000-01-01T00:00:00+0000", False)["fired"] == ["concurrent"]
    r = h.preflight(str(p), "jp", "2999-01-01T00:00:00+0000", False)
    assert r["fired"] == [] and "last written by karen" in r["note"]
    assert h.preflight(str(p), "karen", "2000-01-01T00:00:00+0000", False)["fired"] == []
    write(p, b"abc", "karen", "2020-01-01T00:00:00+0000", baseline={"user": "karen"})
    assert h.preflight(str(p), "jp", "2999-01-01T00:00:00+0000", False)["note"] == ""


@pytest.mark.skipif(shutil.which("git") is None, reason="git not installed")
def test_committed_write_is_not_concurrent(tmp_path):
    def git(*a):
        subprocess.run(["git", "-C", str(tmp_path), "-c", "user.name=t",
                        "-c", "user.email=t@example.org", *a], check=True, capture_output=True)
    git("init", "-q")
    p = tmp_path / "x.dta"
    write(p, b"abc", "karen", "2026-11-20T10:00:00+0000")
    git("add", "x.dta", "x.dta.provenance.json")
    git("commit", "-q", "-m", "karen-output")
    r = h.preflight(str(p), "jp", "2000-01-01T00:00:00+0000", False)
    assert r["fired"] == [] and r["git_commit"]
    write(p, b"abc", "karen", "2026-11-20T11:00:00+0000")         # modified after the commit
    assert h.preflight(str(p), "jp", "2000-01-01T00:00:00+0000", False)["fired"] == ["concurrent"]


def test_json_str_and_user(monkeypatch):
    assert h.json_str('say "hi"') == '"say \\"hi\\""'
    monkeypatch.setenv("USERNAME", "")
    monkeypatch.setenv("LOGNAME", "lg")
    assert h.current_user() == "lg"


# Step 4, decision 3 (docs/qa-audit-2026-12-05/decisions.md): with no
# variable set, the operating system's user, as in R and Python; it gave "".
def test_current_user_falls_back_to_the_os_user(monkeypatch):
    import getpass
    for k in ("USERNAME", "LOGNAME", "USER", "LNAME"):
        monkeypatch.setenv(k, "")
    monkeypatch.setattr(getpass, "getuser", lambda: "osuser")
    assert h.current_user() == "osuser"

    def _no_user():
        raise OSError("no user")

    monkeypatch.setattr(getpass, "getuser", _no_user)
    assert h.current_user() == ""


# dw_save's git calls give up after a timeout, as in R and Python: 60 s by
# default, or CSO_GIT_TIMEOUT. A timeout counts as "not settled" (fail
# closed). Before, this helper used 15 s, Python 10 s and R none.
def test_git_timeout_is_60_unless_the_variable_sets_a_positive_number(monkeypatch):
    monkeypatch.delenv("CSO_GIT_TIMEOUT", raising=False)
    assert h._git_timeout() == 60
    monkeypatch.setenv("CSO_GIT_TIMEOUT", "5")
    assert h._git_timeout() == 5
    # Fractions round up to a whole second, as in R, whose system2() ignores
    # fractions and treats 0 as no timeout at all.
    for frac, whole in (("0.5", 1), ("2.3", 3)):
        monkeypatch.setenv("CSO_GIT_TIMEOUT", frac)
        assert h._git_timeout() == whole, frac
    for bad in ("", "abc", "0", "-3", "inf", "nan"):
        monkeypatch.setenv("CSO_GIT_TIMEOUT", bad)
        assert h._git_timeout() == 60, bad


def test_git_calls_pass_the_timeout_and_a_timeout_is_not_settled(monkeypatch, tmp_path):
    monkeypatch.setenv("CSO_GIT_TIMEOUT", "7")
    seen = []

    def ok_run(args, **kw):
        seen.append(kw.get("timeout"))
        return subprocess.CompletedProcess(args, 0, "main\n", "")

    monkeypatch.setattr(h.subprocess, "run", ok_run)
    f = str(tmp_path / "x.dta")
    assert h.git_settled(f, f + ".provenance.json") is True
    h.git_info(f)
    assert seen and all(t == 7 for t in seen), seen

    def hung_run(args, **kw):
        raise subprocess.TimeoutExpired(args, kw.get("timeout"))

    monkeypatch.setattr(h.subprocess, "run", hung_run)
    assert h.git_settled(f, f + ".provenance.json") is False
    assert h.git_info(f) == ("", "")
