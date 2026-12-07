"""dw_save's git calls give up after a timeout.

Under multi-producer, ``dw_save`` asks git whether the file and its sidecar
arrived through git (``_git_settled``, #178) and records the branch and
commit (``_git_info``). Python gave up after 10 s and R never. Both now use
``_git_timeout()``: 60 s by default, or the ``CSO_GIT_TIMEOUT`` environment
variable. A timeout counts as "not settled", so the concurrent-write check
still runs (fail closed). Stata has no timeout (#334; see
``stata/src/_dw_git.ado``). R mirror: ``r/tests/testthat/test-dw_git_timeout.R``.
"""

from __future__ import annotations

import os
import subprocess
import sys
import time

import pytest

from cso_toolkit import dw_project


def test_g2_the_timeout_is_60_unless_the_variable_sets_a_positive_number(monkeypatch):
    monkeypatch.delenv("CSO_GIT_TIMEOUT", raising=False)
    assert dw_project._git_timeout() == 60
    monkeypatch.setenv("CSO_GIT_TIMEOUT", "5")
    assert dw_project._git_timeout() == 5
    # Fractions round up to a whole second, as in R, whose system2() ignores
    # fractions and treats 0 as no timeout at all.
    for frac, whole in (("0.5", 1), ("2.3", 3)):
        monkeypatch.setenv("CSO_GIT_TIMEOUT", frac)
        assert dw_project._git_timeout() == whole, frac
    for bad in ("", "abc", "0", "-3", "inf", "nan"):
        monkeypatch.setenv("CSO_GIT_TIMEOUT", bad)
        assert dw_project._git_timeout() == 60, bad


def test_g1_the_git_calls_pass_the_timeout(monkeypatch, tmp_path):
    monkeypatch.setenv("CSO_GIT_TIMEOUT", "7")
    seen = []

    def fake_run(args, **kw):
        seen.append(kw.get("timeout"))
        return subprocess.CompletedProcess(args, 0, "main\n", "")

    monkeypatch.setattr(dw_project.subprocess, "run", fake_run)
    f = tmp_path / "x.csv"
    assert dw_project._git_settled(f, str(f) + ".provenance.json") is True
    dw_project._git_info(f)
    assert seen and all(t == 7 for t in seen), seen


def test_g1b_a_timeout_counts_as_not_settled(monkeypatch, tmp_path):
    def fake_run(args, **kw):
        raise subprocess.TimeoutExpired(args, kw.get("timeout"))

    monkeypatch.setattr(dw_project.subprocess, "run", fake_run)
    f = tmp_path / "x.csv"
    assert dw_project._git_settled(f, str(f) + ".provenance.json") is False
    assert dw_project._git_info(f) == {"branch": None, "commit": None}


@pytest.mark.skipif(sys.platform == "win32", reason="the fake git is a shell script")
def test_g3_a_git_that_hangs_is_given_up_on(monkeypatch, tmp_path):
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    git = bin_dir / "git"
    git.write_text("#!/bin/sh\nsleep 5\nexit 0\n")
    git.chmod(0o755)
    monkeypatch.setenv("PATH", str(bin_dir) + os.pathsep + os.environ.get("PATH", ""))
    monkeypatch.setenv("CSO_GIT_TIMEOUT", "1")
    f = tmp_path / "x.csv"
    f.write_text("a\n")
    t0 = time.monotonic()
    assert dw_project._git_settled(f, str(f) + ".provenance.json") is False
    assert time.monotonic() - t0 < 4.5
